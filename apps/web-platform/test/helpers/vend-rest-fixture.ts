/**
 * REST write fixtures for the credential broker's tests (#13872). The body is given as literal JSON text and hashed as those
 * bytes with `node:crypto`: this file never serializes an object and never imports the parser under test, so a fixture cannot
 * agree with a defect in either.
 */
import { createHash } from "node:crypto";

export const VEND_REST_REPO = "example-org/example-repo";

export type VendRestFixtureEndpoint = "pull-request" | "issue-comment";

/** A valid pull request body: the three required members and a description. */
export const PR_BODY_TEXT = '{"title":"Fix the login form","head":"feat/login","base":"main","body":"Adds the missing check."}';
/** A valid comment body. */
export const COMMENT_BODY_TEXT = '{"body":"Looks good to me."}';

const PATHS: Record<VendRestFixtureEndpoint, (repository: string) => string> = {
  "pull-request": (r) => `/repos/${r}/pulls`,
  "issue-comment": (r) => `/repos/${r}/issues/7/comments`,
};

export interface VendRestFixture {
  bytes: Buffer;
  bodyBytes: number;
  fields: {
    method: string;
    repository: string;
    path: string;
    query: "";
    body_sha256: string;
    body: string;
  };
}

/** The `rest` fields of a write (without `kind` and `host`, which the builder adds) and the bytes they were made from. */
export function restVend(opts: { endpoint?: VendRestFixtureEndpoint; bodyText?: string; repository?: string } = {}): VendRestFixture {
  const endpoint = opts.endpoint ?? "issue-comment";
  const repository = opts.repository ?? VEND_REST_REPO;
  const text = opts.bodyText ?? (endpoint === "pull-request" ? PR_BODY_TEXT : COMMENT_BODY_TEXT);
  const bytes = Buffer.from(text, "utf8");
  return {
    bytes,
    bodyBytes: bytes.length,
    fields: {
      method: "POST",
      repository,
      path: PATHS[endpoint](repository),
      query: "",
      body_sha256: createHash("sha256").update(bytes).digest("hex"),
      body: text,
    },
  };
}
