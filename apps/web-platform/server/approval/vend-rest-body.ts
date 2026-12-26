/**
 * The JSON body of a credential-broker REST write (#13872): the one parser of the classifier, the hashed-action schema and
 * the card's view, so none of them can disagree about what an approval shows. It accepts only a body the card can show whole,
 * member by member; everything else is null, and the write is refused without a card.
 *
 * A leaf: it imports nothing at run time. `canonical.ts` imports it, never the reverse, because a cycle there would break the
 * eight tool-call approvals at load. It never throws, never logs and never returns any part of a refused body: the text is
 * written by the agent and may hold personal data.
 *
 * What the card leaves out is JSON white space, escape spelling and member order. They change `body_sha256`, not the values
 * GitHub receives.
 */
import type { VendRestTemplate } from "./canonical";

/** The most raw UTF-8 bytes of JSON one approval covers. `classify.ts` and the schema check it before they parse. */
export const VEND_REST_BODY_CAP_BYTES = 65_536;

export type VendRestBody =
  | { endpoint: "pull-request"; title: string; head: string; base: string; body?: string; draft?: boolean; maintainerCanModify?: boolean }
  | { endpoint: "issue-comment"; body: string };

/**
 * Whether every string (keys too) is free of U+0000 and unpaired surrogates. `jsonb` holds neither. A REST
 * body has a second reason: a raw unpaired surrogate hashes like U+FFFD, so one `body_sha256` would cover two texts. The
 * parser checks the decoded values, so an escaped one is refused too.
 */
export function isStorable(v: unknown): boolean {
  if (typeof v === "string") return !v.includes("\u0000") && v.isWellFormed();
  if (typeof v !== "object" || v === null) return true;
  return Object.entries(v).every(([k, x]) => isStorable(k) && isStorable(x));
}

const isText = (v: unknown): boolean => typeof v === "string";
const isFlag = (v: unknown): boolean => typeof v === "boolean";
/** One line of 1 to 256 code points, not only white space: a blank title would look like a lost value on the card. */
const isTitle = (v: unknown): boolean => typeof v === "string" && /\S/u.test(v) && [...v].length <= 256 && !/\p{Cc}/u.test(v);
/** Printable ASCII without a space, the rule a push's ref already has: no look-alike branch name reaches the card. */
const isBranch = (v: unknown): boolean => typeof v === "string" && /^[\x21-\x7e]{1,255}$/.test(v);

interface Member<K extends string = string> {
  /** The name in `VendRestBody`. */
  as: K;
  required: boolean;
  ok: (v: unknown) => boolean;
}

/** The table of one endpoint: every member it accepts has a field in `VendRestBody`, and `vendBody` must show every field. */
type Table<E extends VendRestBody["endpoint"]> = E extends unknown
  ? { endpoint: E; members: Record<string, Member<Exclude<keyof Extract<VendRestBody, { endpoint: E }> & string, "endpoint">>> }
  : never;

/** The members each endpoint may carry. `satisfies` makes an endpoint of `VEND_REST_ENDPOINTS` without a table a compile error. */
const BODIES = {
  "/repos/{repo}/pulls": {
    endpoint: "pull-request",
    members: {
      title: { as: "title", required: true, ok: isTitle },
      head: { as: "head", required: true, ok: isBranch },
      base: { as: "base", required: true, ok: isBranch },
      body: { as: "body", required: false, ok: isText },
      draft: { as: "draft", required: false, ok: isFlag },
      maintainer_can_modify: { as: "maintainerCanModify", required: false, ok: isFlag },
    },
  },
  "/repos/{repo}/issues/{n}/comments": {
    endpoint: "issue-comment",
    members: { body: { as: "body", required: true, ok: isText } },
  },
} satisfies Record<VendRestTemplate, Table<VendRestBody["endpoint"]>>;

/** The member names of an endpoint, for the test that every accepted member has a place on the card. */
export const vendRestMemberNames = (template: VendRestTemplate): string[] => Object.keys(BODIES[template].members);

/** The exact text, or null when the bytes are not UTF-8. A byte order mark is kept, so the parser refuses it. */
export function decodeVendRestBody(bytes: Uint8Array): string | null {
  try {
    return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
  } catch {
    return null;
  }
}

/**
 * How many members the JSON text spells out. Only for text `JSON.parse` accepted: the expression then consumes whole string
 * tokens from left to right, so a colon quoted inside a value is never counted.
 * The colon group is optional ON PURPOSE. Requiring it makes the scan quadratic (64 KiB of `\"`: 5.5 s against 0.8 ms), and
 * the dispatcher runs this for every user.
 */
function countMembers(text: string): number {
  let n = 0;
  for (const m of text.matchAll(/"(?:[^"\\]|\\.)*"(\s*:)?/g)) if (m[1] !== undefined) n++;
  return n;
}

/**
 * The members of the body, or null for anything the card could not show whole: not a JSON object, a member that is unknown,
 * missing, sent twice (escaped spellings included) or of the wrong type, text `isStorable` refuses, or a template without a
 * table. The caller checks `VEND_REST_BODY_CAP_BYTES` first.
 */
export function parseVendRestBody(template: VendRestTemplate, text: string): VendRestBody | null {
  if (!Object.hasOwn(BODIES, template)) return null;
  const { endpoint, members }: { endpoint: VendRestBody["endpoint"]; members: Record<string, Member> } = BODIES[template];
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    // The error is dropped, not reported: its message can quote the body.
    return null;
  }
  if (typeof value !== "object" || value === null || Array.isArray(value)) return null;
  const sent = value as Record<string, unknown>;
  const names = Object.keys(sent);
  if (!names.every((name) => Object.hasOwn(members, name) && members[name].ok(sent[name]))) return null;
  if (!Object.entries(members).every(([name, m]) => !m.required || Object.hasOwn(sent, name))) return null;
  if (countMembers(text) !== names.length || !isStorable(sent)) return null;
  // The cast is what `Table` guarantees: each name is a field of this endpoint, and `ok` checked its value.
  return { endpoint, ...Object.fromEntries(names.map((name) => [members[name].as, sent[name]])) } as VendRestBody;
}
