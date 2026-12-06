#!/usr/bin/env bun
// keyward-admin: the operator's signed control path for keyward (ADR-341).
//
//   keygen                         full key, lock-only key, age identity
//   window --label L --minutes N [--expect-kek] [--pin-ipv4 A | --no-pin]
//   lock [--lock-key] [--reason TEXT]
//   arm
//   status
//   ack-recovery --label L         age identity on stdin
//   deploy [--minter-token-file F] attended terraform apply of apps/keyward/infra
//
// Keys live in $KEYWARD_HOME (default ~/.config/keyward), mode 0600 in a 0700
// directory; anything readable by group or others is refused. Secrets are
// never printed, except R by ack-recovery, which exists to show it once.
// Canonicalization comes from the Worker's own crypto.js, so the CLI and the
// DO cannot disagree on the signed bytes.

import { spawnSync } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, openSync, readFileSync, readSync, rmSync, statSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { b64, canonical, sha256Hex, unb64 } from "../worker/src/crypto.js";
import { ADMIN_KEYS } from "../worker/src/config.js";

const enc = new TextEncoder();
const HERE = dirname(new URL(import.meta.url).pathname);
const REPO = resolve(HERE, "../../..");
const INFRA = resolve(HERE, "../infra");
const CF_API = "https://api.cloudflare.com/client/v4";

export class AdminError extends Error {}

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

export const baseUrl = () => assertHttps(process.env.KEYWARD_URL ?? "https://keyward.soleur.ai");

// Refuse a secret file that group or others can read, or that is not a file.
export function readSecretFile(path: string): string {
  let st;
  try {
    st = statSync(path);
  } catch {
    throw new AdminError(`missing: ${path}`);
  }
  if (!st.isFile()) throw new AdminError(`not a regular file: ${path}`);
  if ((st.mode & 0o077) !== 0) throw new AdminError(`refusing ${path}: mode ${(st.mode & 0o777).toString(8)} is readable by group or others (chmod 600)`);
  return readFileSync(path, "utf8").trim();
}

function writeSecretFile(path: string, data: string) {
  if (existsSync(path)) throw new AdminError(`refusing to overwrite ${path}`);
  mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
  chmodSync(dirname(path), 0o700);
  writeFileSync(path, `${data}\n`, { mode: 0o600, flag: "wx" });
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

const LABEL_SCOPED = new Set(["window", "ack-recovery"]);

// Build the exact signed request the DO verifies (D3).
export async function adminRequest(
  op: string,
  fields: Record<string, unknown>,
  key: CryptoKey,
  { base = baseUrl(), ttlS = 300, nonce = crypto.randomUUID().replace(/-/g, "") } = {},
): Promise<Request> {
  const body = JSON.stringify({ ...fields, nonce, not_after: Math.floor(Date.now() / 1000) + ttlS });
  const label = LABEL_SCOPED.has(op) ? String(fields.label ?? "") : "";
  const path = `/v1/admin/${op}`;
  const msg = canonical({ method: "POST", path, label, counterOrNonce: nonce, bodySha256: await sha256Hex(body) });
  const sig = b64(new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, enc.encode(msg))));
  return new Request(`${assertHttps(base)}${path}`, { method: "POST", headers: { "content-type": "application/json", sig }, body });
}

async function send(req: Request): Promise<any> {
  const res = await fetch(req, { signal: AbortSignal.timeout(20000) });
  const text = await res.text();
  let j: any = null;
  try {
    j = JSON.parse(text);
  } catch {}
  if (!res.ok) throw new AdminError(`${new URL(req.url).pathname} -> ${res.status} ${j?.reason ?? j?.error ?? text.slice(0, 200)}`);
  return j;
}

// --- argument parsing ---------------------------------------------------------
export function parseArgs(argv: string[]) {
  const [cmd, ...rest] = argv;
  const flags: Record<string, string | true> = {};
  for (let i = 0; i < rest.length; i++) {
    const a = rest[i];
    if (!a.startsWith("--")) throw new AdminError(`unexpected argument: ${a}`);
    const next = rest[i + 1];
    if (next !== undefined && !next.startsWith("--")) {
      flags[a.slice(2)] = next;
      i++;
    } else flags[a.slice(2)] = true;
  }
  return { cmd, flags };
}

const flagStr = (f: Record<string, string | true>, k: string) => (typeof f[k] === "string" ? (f[k] as string) : undefined);
const fullKeyPath = () => join(keywardHome(), "admin-full.key");
const lockKeyPath = () => join(keywardHome(), "admin-lock.key");

// Read one line from the controlling terminal (stdin may carry the age identity).
function ttyLine(prompt: string): string {
  process.stderr.write(prompt);
  let fd: number;
  try {
    fd = openSync("/dev/tty", "r");
  } catch {
    throw new AdminError("no terminal: this step is attended and needs a typed answer");
  }
  const buf = Buffer.alloc(256);
  let out = "";
  for (;;) {
    const n = readSync(fd, buf, 0, buf.length, null);
    if (n <= 0) break;
    out += buf.subarray(0, n).toString("utf8");
    if (out.includes("\n")) break;
  }
  return out.split("\n")[0].trim();
}

function run(cmd: string, args: string[], opts: { env?: Record<string, string>; input?: string | Uint8Array; capture?: boolean; cwd?: string } = {}) {
  const r = spawnSync(cmd, args, {
    cwd: opts.cwd,
    env: opts.env ?? (process.env as Record<string, string>),
    input: opts.input,
    stdio: [opts.input === undefined ? "inherit" : "pipe", opts.capture ? "pipe" : "inherit", "inherit"],
  });
  if (r.error) throw new AdminError(`${cmd}: ${r.error.message}`);
  return { status: r.status ?? 1, stdout: r.stdout ? r.stdout.toString() : "" };
}

function need(cmd: string) {
  if (spawnSync("sh", ["-c", `command -v ${cmd}`]).status !== 0) throw new AdminError(`${cmd} is not installed`);
}

// --- commands -------------------------------------------------------------------
async function keygen() {
  need("age-keygen");
  const home = keywardHome();
  for (const p of [fullKeyPath(), lockKeyPath(), join(home, "age-identity.txt")]) if (existsSync(p)) throw new AdminError(`refusing to overwrite ${p}`);
  const full = await newKeyPair();
  const lock = await newKeyPair();
  writeSecretFile(fullKeyPath(), full.privB64);
  writeSecretFile(lockKeyPath(), lock.privB64);
  const agePath = join(home, "age-identity.txt");
  if (run("age-keygen", ["-o", agePath], { capture: true }).status !== 0) throw new AdminError("age-keygen failed");
  chmodSync(agePath, 0o600);
  const recipient = run("age-keygen", ["-y", agePath], { capture: true }).stdout.trim();
  console.log(`Wrote ${fullKeyPath()}, ${lockKeyPath()} and ${agePath} (mode 0600).

Commit these PUBLIC keys to apps/keyward/worker/src/config.js (a PR before deploy):
  full: "${full.pubB64}",
  lock: "${lock.pubB64}",

age recipient for the host's recovery R (slice B): ${recipient}

Now: copy all three files to the password manager, move age-identity.txt OFFLINE
(kept apart from the admin keys), then delete the local age-identity.txt.`);
}

async function windowCmd(f: Record<string, string | true>) {
  const label = flagStr(f, "label");
  const minutes = Number(flagStr(f, "minutes") ?? "15");
  if (!label) throw new AdminError("--label is required");
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 30) throw new AdminError("--minutes must be 1..30");
  const pin = f["no-pin"] === true ? null : flagStr(f, "pin-ipv4");
  if (pin === undefined) throw new AdminError("give --pin-ipv4 <address>, or --no-pin (refused for prd by keyward)");
  const body = { label, expect_kek: f["expect-kek"] === true, pinned_ipv4: pin, window_not_after: Math.floor(Date.now() / 1000) + minutes * 60 };
  console.log(JSON.stringify(await send(await adminRequest("window", body, await loadPrivateKey(fullKeyPath())))));
}

async function lockCmd(f: Record<string, string | true>) {
  const key = await loadPrivateKey(f["lock-key"] === true ? lockKeyPath() : fullKeyPath());
  const reason = flagStr(f, "reason");
  console.log(JSON.stringify(await send(await adminRequest("lock", reason ? { reason } : {}, key))));
}

async function armCmd() {
  console.log(JSON.stringify(await send(await adminRequest("arm", {}, await loadPrivateKey(fullKeyPath())))));
}

async function statusJson() {
  return send(await adminRequest("status", {}, await loadPrivateKey(fullKeyPath())));
}

async function ackRecovery(f: Record<string, string | true>) {
  need("age");
  const label = flagStr(f, "label");
  if (!label) throw new AdminError("--label is required");
  if (process.stdin.isTTY) throw new AdminError("pipe the age identity on stdin (from the password manager)");
  const identity = await new Response(Bun.stdin.stream()).text();
  const st = await statusJson();
  const entry = (st.labels ?? []).find((l: any) => l.label === label);
  if (!entry?.recovery) throw new AdminError(`no recovery record for ${label}`);
  if (entry.recovery.acked) throw new AdminError(`${label}: recovery already acknowledged`);
  if (typeof entry.recovery.age_r !== "string") throw new AdminError(`${label}: no age_r in status`);
  const dir = mkdtempSync(join(tmpdir(), "keyward-ack-"));
  chmodSync(dir, 0o700);
  try {
    const ct = join(dir, "r.age");
    writeFileSync(ct, entry.recovery.age_r, { mode: 0o600 });
    const r = spawnSync("age", ["--decrypt", "-i", "/dev/stdin", ct], { input: identity, stdio: ["pipe", "pipe", "inherit"] });
    if (r.status !== 0 || !r.stdout?.length) throw new AdminError("age could not decrypt age_r with that identity");
    const R = new Uint8Array(r.stdout);
    const got = await sha256Hex(R);
    if (got !== entry.recovery.r_sha256) throw new AdminError(`${label}: sha256(R) ${got} does not match the enrolled r_sha256 ${entry.recovery.r_sha256}`);
    process.stderr.write(`\nR for ${label} (copy it to the password manager now):\n\n  ${new TextDecoder().decode(R).trim()}\n\n`);
    if (ttyLine('Type "saved" once R is in the password manager: ') !== "saved") throw new AdminError("not acknowledged; nothing sent");
    const res = await send(await adminRequest("ack-recovery", { label, r_sha256: got }, await loadPrivateKey(fullKeyPath())));
    console.log(JSON.stringify(res));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// --- deploy (attended; D2, C6) ------------------------------------------------------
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

async function deploy(f: Record<string, string | true>) {
  for (const c of ["terraform", "doppler", "git", "bash", "jq", "curl"]) need(c);
  if (!adminKeysCommitted()) throw new AdminError("ADMIN_KEYS in config.js are null: run keygen and merge the public keys first");

  // The watcher hashes main's apps/keyward/worker/src; deploy exactly that.
  run("git", ["-C", REPO, "fetch", "--quiet", "origin", "main"]);
  const head = run("git", ["-C", REPO, "rev-parse", "HEAD"], { capture: true }).stdout.trim();
  const main = run("git", ["-C", REPO, "rev-parse", "origin/main"], { capture: true }).stdout.trim();
  if (!head || head !== main) throw new AdminError(`HEAD ${head.slice(0, 10)} is not origin/main ${main.slice(0, 10)}: deploy from main`);
  if (run("git", ["-C", REPO, "status", "--porcelain", "--", "apps/keyward"], { capture: true }).stdout.trim()) throw new AdminError("apps/keyward has local changes");

  const deployToken = readSecretFile(process.env.KEYWARD_DEPLOY_TOKEN_FILE ?? join(keywardHome(), "deploy-token"));
  const minterFile = flagStr(f, "minter-token-file");
  const minterToken = minterFile ? readSecretFile(minterFile) : null;

  const account = dopplerGet("soleur", "prd_terraform", "CF_ACCOUNT_ID");
  const zone = dopplerGet("soleur", "prd_terraform", "CF_ZONE_ID");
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
  if (audit.status !== 0) throw new AdminError(`custody audit exit ${audit.status}: narrow the flagged holders first (README, Custody)`);

  // An explicit, minimal environment: no Doppler-wide injection, so nothing
  // planted in a config can stand in for the deploy token or the backend.
  const env: Record<string, string> = {
    PATH: process.env.PATH ?? "",
    HOME: homedir(),
    TF_IN_AUTOMATION: "1",
    TF_INPUT: "0",
    AWS_ACCESS_KEY_ID: dopplerGet("soleur-infra-privileged", "prd", "TF_STATE_AWS_ACCESS_KEY_ID"),
    AWS_SECRET_ACCESS_KEY: dopplerGet("soleur-infra-privileged", "prd", "TF_STATE_AWS_SECRET_ACCESS_KEY"),
    TF_VAR_doppler_token_tf: dopplerGet("soleur-infra-privileged", "prd", "DOPPLER_TOKEN_TF"),
    TF_VAR_cf_account_id: account,
    TF_VAR_cf_zone_id: zone,
    TF_VAR_keyward_cf_deploy_token: deployToken,
  };
  if (minterToken) env.TF_VAR_keyward_cf_minter_token = minterToken;

  const plan = join(INFRA, "tfplan");
  try {
    if (run("terraform", ["init", "-input=false"], { env, cwd: INFRA }).status !== 0) throw new AdminError("terraform init failed");
    const p = run("terraform", ["plan", "-input=false", "-detailed-exitcode", "-out", plan], { env, cwd: INFRA });
    if (p.status === 0) {
      console.error("== no changes");
    } else if (p.status === 2) {
      // terraform show renders sensitive values as (sensitive value); print only that form.
      run("terraform", ["show", "-no-color", plan], { env, cwd: INFRA });
      if (ttyLine('Type "deploy keyward" to apply this plan: ') !== "deploy keyward") throw new AdminError("not confirmed; nothing applied");
      if (run("terraform", ["apply", "-input=false", plan], { env, cwd: INFRA }).status !== 0) throw new AdminError("terraform apply failed");
    } else throw new AdminError("terraform plan failed");
  } finally {
    rmSync(plan, { force: true });
  }
  await smoke();
}

async function smoke() {
  const base = baseUrl();
  console.error("== smoke");
  const h: any = await (await fetch(`${base}/health`, { signal: AbortSignal.timeout(20000) })).json();
  if (h?.status !== "ok") throw new AdminError(`/health: ${JSON.stringify(h)}`);
  const unsigned = await fetch(`${base}/v1/admin/status`, { method: "POST", body: JSON.stringify({ nonce: "smoke-unsigned-000", not_after: 0 }), signal: AbortSignal.timeout(20000) });
  if (unsigned.status !== 401) throw new AdminError(`unsigned status returned ${unsigned.status}, expected 401`);
  const st = await statusJson();
  console.error(`== ok: /health ok, unsigned 401, status labels=${(st.labels ?? []).length} locked=${Boolean(st.global_lock)}`);
}

const USAGE = `usage: keyward-admin <keygen|window|lock|arm|status|ack-recovery|deploy|smoke> [flags]  (see header of ${HERE}/keyward-admin.ts)`;

export async function main(argv: string[]): Promise<number> {
  const { cmd, flags } = parseArgs(argv);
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
    default:
      console.error(USAGE);
      return 64;
  }
  return 0;
}

if (import.meta.main) {
  main(process.argv.slice(2)).then(
    (rc) => process.exit(rc),
    (e) => {
      console.error(`keyward-admin: ${e instanceof AdminError ? e.message : e?.stack ?? e}`);
      process.exit(1);
    },
  );
}
