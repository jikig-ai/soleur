import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";

/** git's blob id of some bytes: sha1 of "blob <len>\0<bytes>", the value `git hash-object` prints. The one copy in test/. */
export function gitBlobSha(bytes: Buffer): string {
  return createHash("sha1").update(`blob ${bytes.length}\0`).update(bytes).digest("hex");
}

/**
 * git's blob id of a file's bytes (`gitBlobSha` of its contents). A missing file hashes as empty, so a pin test fails
 * on the id instead of throwing. The migration tests pin an applied forward file to the body shared dev applied (an
 * applied migration is immutable, comments included).
 */
export const blobId = (p: string): string => gitBlobSha(existsSync(p) ? readFileSync(p) : Buffer.alloc(0));
