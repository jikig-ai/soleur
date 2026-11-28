import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { readdir, stat } from "node:fs/promises";
import { createRequire } from "node:module";
import { request } from "node:http";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

const mode = process.argv[2];
const fenced = mode !== "baseline";
const { Client } = createRequire(import.meta.url)("pg");
const db = new Client({ connectionString: "postgres://postgres@127.0.0.1/postgres", query_timeout: 3000 });

const base = new URL("http://127.0.0.1:5000");
const root = "/tmp/dsar-storage-fixture";
const key = "local-only-fixture-signing-material-not-a-credential";
const owner = "00000000-0000-4000-8000-000000000001";
const bucket = "dsar-attempt-fixture";
const firstChunk = Buffer.from("synthetic interrupted archive prefix\n");
const lastChunk = Buffer.from("synthetic interrupted archive suffix\n");
const crashPath = owner + "/crash-attempt.zip";

function bearer(role) {
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const payload = encode({ role, sub: owner, exp: Math.floor(Date.now() / 1000) + 60 });
  const unsigned = encode({ alg: "HS256", typ: "JWT" }) + "." + payload;
  return "Bearer " + unsigned + "." + createHmac("sha256", key).update(unsigned).digest("base64url");
}

async function waitFor(probe, limitMs, reason) {
  const deadline = Date.now() + limitMs;
  do {
    const result = await probe();
    if (result) return result;
    await delay(30);
  } while (Date.now() < deadline);
  throw new Error(reason);
}

async function physicalBytes(directory = root) {
  const entries = await readdir(directory, { withFileTypes: true }).catch((err) => {
    if (err.code === "ENOENT") return [];
    throw err;
  });
  const sizes = await Promise.all(entries.map(async (entry) => {
    const path = join(directory, entry.name);
    return entry.isDirectory() ? physicalBytes(path) : (await stat(path)).size;
  }));
  return sizes.reduce((total, size) => total + size, 0);
}

function objectUrl(bucketName, path, prefix = "/object/authenticated/") {
  return new URL(prefix + bucketName + "/" + path, base);
}

async function readObject(bucketName, path, role) {
  return fetch(objectUrl(bucketName, path), {
    headers: { authorization: bearer(role) },
    signal: AbortSignal.timeout(3_000),
  });
}

async function assertObjectMissing(response, message) {
  const body = await response.json();
  assert.ok(response.status >= 400 && response.status < 500, message);
  assert.equal(String(body.statusCode), "404", message + ": " + JSON.stringify(body));
}

async function openAuthority(path) {
  if (!fenced) return;
  const result = await db.query(
    "insert into dsar_fixture.upload_attempts (object_name, closes_at) values ($1, clock_timestamp() + interval '30 seconds')",
    [path],
  );
  assert.equal(result.rowCount, 1);
}

async function signedUploadUrl(path) {
  const uploadUrl = objectUrl(bucket, path, "/object/upload/sign/");
  const response = await fetch(uploadUrl, {
    method: "POST",
    headers: { authorization: bearer("service_role") },
    signal: AbortSignal.timeout(3_000),
  });
  assert.equal(response.status, 200, "Storage generated scoped upload token");
  const { token } = await response.json();
  const { exp } = JSON.parse(Buffer.from(token.split(".")[1], "base64url"));
  assert.ok(exp * 1000 > Date.now() && exp * 1000 - Date.now() <= 6_000, "short token expiry was configured");
  uploadUrl.searchParams.set("token", token);
  return { uploadUrl, expiresAt: exp * 1000 };
}

async function sendBytes(url, method, body, role) {
  const headers = { "content-type": "application/zip" };
  if (role) headers.authorization = bearer(role);
  return fetch(url, { method, headers, body, signal: AbortSignal.timeout(3_000) });
}

async function privateNamespaceControl() {
  const legacyPath = owner + "/legacy-control.zip";
  const legacy = await sendBytes(objectUrl("dsar-exports", legacyPath, "/object/"), "POST", firstChunk, "service_role");
  assert.equal(legacy.status, 200, "legacy upload response: " + await legacy.text());
  assert.equal((await readObject("dsar-exports", legacyPath, "authenticated")).status, 200, "legacy positive owner policy control");

  const path = owner + "/accepted-control.zip";
  await openAuthority(path);
  const { uploadUrl } = await signedUploadUrl(path);
  const wrongObject = new URL(uploadUrl);
  wrongObject.pathname = wrongObject.pathname.replace("accepted-control.zip", "other.zip");
  assert.equal((await sendBytes(wrongObject, "PUT", firstChunk)).status, 400, "token cannot write a different object");
  assert.equal((await sendBytes(uploadUrl, "PUT", firstChunk)).status, 200, "live authority can upload");
  const duplicate = await sendBytes(uploadUrl, "PUT", lastChunk);
  assert.ok(duplicate.status >= 400 && duplicate.status < 500, "a committed object cannot be changed");
  const serviceRead = await readObject(bucket, path, "service_role");
  assert.equal(serviceRead.status, 200);
  assert.deepEqual(Buffer.from(await serviceRead.arrayBuffer()), firstChunk, "committed object contains exact bytes");
  for (const role of ["anon", "authenticated"]) {
    await assertObjectMissing(await readObject(bucket, path, role), "private attempt cannot be read through tenant API");
  }
  console.log("PRIVATE_NAMESPACE_CONTROL=passed");
}

function startUpload(url) {
  let upload;
  const completed = new Promise((resolve, reject) => {
    upload = request(url, {
      method: "PUT",
      headers: { "content-type": "application/zip", "content-length": firstChunk.length + lastChunk.length },
      signal: AbortSignal.timeout(14_000),
    }, (result) => {
      result.resume();
      result.once("end", () => resolve(result.statusCode));
      result.once("error", reject);
    });
    upload.once("error", reject);
  });
  completed.catch(() => {});
  return { upload, completed };
}

async function probeLateUpload(reason) {
  const path = owner + "/" + reason + "-attempt.zip";
  const before = await physicalBytes();
  await openAuthority(path);
  const { uploadUrl, expiresAt } = await signedUploadUrl(path);
  if (fenced && reason === "expired") {
    const result = await db.query("update dsar_fixture.upload_attempts set closes_at = $1 where object_name = $2", [new Date(expiresAt), path]);
    assert.equal(result.rowCount, 1);
  }
  const { upload, completed } = startUpload(uploadUrl);
  try {
    upload.write(firstChunk);
    await waitFor(async () => (await physicalBytes()) === before + firstChunk.length, 3_000, "first chunk never reached storage");
    if (reason === "revoked") {
      const result = await db.query("update dsar_fixture.upload_attempts set revoked = true where object_name = $1", [path]);
      assert.equal(result.rowCount, 1);
    } else {
      await delay(Math.max(0, expiresAt - Date.now() + 150));
    }
    const fresh = await sendBytes(uploadUrl, "PUT", firstChunk);
    assert.ok(fresh.status >= 400 && fresh.status < 500, "a fresh request with closed authority must be denied");

    upload.end(lastChunk);
    const lateStatus = await completed;
    const read = await readObject(bucket, path, "service_role");
    console.log(`${reason} fresh=${fresh.status} late=${lateStatus} read=${read.status}`);
    if (!fenced) {
      assert.equal(lateStatus, 200, "an expired token still lets an in-flight upload complete");
      assert.equal(read.status, 200);
      return;
    }
    assert.ok(lateStatus >= 400, "a closed authority committed object metadata");
    await assertObjectMissing(read, "a retired upload became readable");
    await waitFor(async () => (await physicalBytes()) === before, 2_000, "rejected upload left physical bytes");
    console.log(`${reason} physical_cleanup=verified`);
  } finally {
    upload.destroy();
  }
}

async function startInterruptedUpload() {
  await openAuthority(crashPath);
  const { uploadUrl } = await signedUploadUrl(crashPath);
  const { upload, completed } = startUpload(uploadUrl);
  try {
    upload.write(firstChunk);
    await waitFor(async () => (await physicalBytes()) === firstChunk.length, 3_000, "crash fixture never stored first chunk");
    const result = await db.query("update dsar_fixture.upload_attempts set revoked = true where object_name = $1", [crashPath]);
    assert.equal(result.rowCount, 1);
    console.log("INTERRUPTED_UPLOAD_READY");
    await completed;
    throw new Error("upload finished before the fixture interrupted Storage");
  } finally {
    upload.destroy();
  }
}

async function checkInterruptedUploadAfterRestart() {
  const { rows } = await db.query("select revoked from dsar_fixture.upload_attempts where object_name = $1", [crashPath]);
  assert.deepEqual(rows, [{ revoked: true }], "revocation survived the crash");
  const read = await readObject(bucket, crashPath, "service_role");
  await assertObjectMissing(read, "interrupted object must have no visible metadata");
  assert.equal(await physicalBytes(), firstChunk.length, "physical bytes survived restart");

  const deletion = await fetch(new URL("/object/" + bucket, base), {
    method: "DELETE",
    headers: { authorization: bearer("service_role"), "content-type": "application/json" },
    body: JSON.stringify({ prefixes: [crashPath] }),
    signal: AbortSignal.timeout(3_000),
  });
  assert.equal(deletion.status, 200, "bulk delete returned success");
  assert.deepEqual(await deletion.json(), [], "bulk delete found no object metadata");
  assert.equal(await physicalBytes(), firstChunk.length, "successful API deletion left the interrupted bytes");
  console.log("INTERRUPTED_UPLOAD_METADATA_ABSENT_PHYSICAL_BYTES_PRESENT");
}

if (fenced) await db.connect();
try {
  if (mode === "crash-start") {
    await startInterruptedUpload();
  } else if (mode === "crash-recover") {
    await checkInterruptedUploadAfterRestart();
  } else {
    await privateNamespaceControl();
    await probeLateUpload("expired");
    if (fenced) await probeLateUpload("revoked");
  }
} finally {
  if (fenced) await db.end();
}
