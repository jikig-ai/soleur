// Assemble a synthetic claim's ZIP with the application archive builder.
import { readFile, rm } from "node:fs/promises";
import { isUuid } from "@/lib/is-uuid";
import { buildArchiveToDisk, readDsarNoticeSnapshot } from "@/server/dsar-export";

async function main() {
  const [jobId, userId, workspaceId, claimId] = process.argv.slice(2);
  const endpoint = new URL(process.env.SUPABASE_URL ?? "");
  if (endpoint.protocol !== "http:" || endpoint.hostname !== "127.0.0.1" ||
      ![jobId, userId, workspaceId, claimId].every(isUuid)) {
    throw new Error("Expected a disposable loopback endpoint and a synthetic job claim");
  }
  const signal = AbortSignal.timeout(10_000);
  const snapshot = await readDsarNoticeSnapshot({ jobId, userId, workspaceId, claimId }, signal);
  const archive = await buildArchiveToDisk(
    jobId, userId, [snapshot], { source: "none", roots: [], aliases: [] }, Buffer.alloc(32), signal,
  );
  try {
    process.stdout.write(await readFile(archive.localPath));
  } finally {
    await rm(archive.localPath);
  }
}

void main().catch((error: unknown) => {
  process.stderr.write(`Archive fixture failed: ${String(error)}\n`);
  process.exitCode = 1;
});
