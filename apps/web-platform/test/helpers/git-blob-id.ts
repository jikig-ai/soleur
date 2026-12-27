import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";

/**
 * git's blob id of some bytes: sha1 of "blob <len>\0<bytes>", the value `git hash-object` prints. Test fakes and pins
 * import it from here. The server keeps its own `gitBlobSha` (server/c4-stage-sources.ts) on purpose: a fake that
 * shared the formula of the code under test would agree with a wrong formula instead of catching it.
 */
export function gitBlobSha(bytes: Buffer): string {
  return createHash("sha1").update(`blob ${bytes.length}\0`).update(bytes).digest("hex");
}

/**
 * git's blob id of a file's bytes (`gitBlobSha` of its contents). A missing file hashes as empty, so a pin test fails
 * on the id instead of throwing. The migration tests pin an applied forward file to the body shared dev applied (an
 * applied migration is immutable, comments included).
 */
export const blobId = (p: string): string => gitBlobSha(existsSync(p) ? readFileSync(p) : Buffer.alloc(0));
