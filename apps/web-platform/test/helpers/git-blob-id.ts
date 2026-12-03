import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";

/**
 * git's blob id of a file's bytes: sha1 of "blob <len>\0<bytes>", the value `git hash-object <file>` prints. A missing
 * file hashes as empty, so a pin test fails on the id instead of throwing. The migration tests pin an applied
 * forward file to the body shared dev applied (an applied migration is immutable, comments included).
 */
export const blobId = (p: string): string => {
  const bytes = existsSync(p) ? readFileSync(p) : Buffer.alloc(0);
  return createHash("sha1").update(`blob ${bytes.length}\0`).update(bytes).digest("hex");
};
