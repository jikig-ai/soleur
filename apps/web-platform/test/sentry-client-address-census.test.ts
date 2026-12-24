// Every dynamic address of the app against the browser's address clean-up (#14616).
//
// The two prefix lists are written by hand. Without this file a new page whose address holds a token or a
// document name would send it to Sentry, against the published privacy texts, with every test green.
import { readdirSync, readFileSync, existsSync } from "node:fs";
import { join, relative, resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { scrubString } from "@/instrumentation-client";
import { reduceTokenPath } from "@/lib/sentry-url-sanitize";

const ROOT = resolve(__dirname, "..");
const APP = join(ROOT, "app");

const RECORD_ID = "a record id: it names no person, and a UUID is replaced anyway";
/** Dynamic addresses that may stay readable, each with the reason. */
const EXEMPT: Record<string, string> = {
  "/api/approvals/[id]": RECORD_ID,
  "/api/crm/contacts/[id]": RECORD_ID,
  "/api/dashboard/today/[id]": RECORD_ID,
  "/api/inbox/[id]": RECORD_ID,
  "/api/inbox/emails/[id]": RECORD_ID,
  "/api/services/candidates/[credentialId]": RECORD_ID,
  "/api/services/credentials/[apiKeyVersionId]": RECORD_ID,
  "/api/services/grants/[grantId]": RECORD_ID,
  "/api/workspace/[id]": RECORD_ID,
  "/dashboard/approvals/[id]": RECORD_ID,
  "/dashboard/chat/[conversationId]": RECORD_ID,
  "/dashboard/inbox/email/[emailId]": RECORD_ID,
  "/api/workstream/issues/[number]": "an issue number",
  "/api/internal/legal-acceptance/[key]": "called by our servers only, never by a browser",
};

function dynamicAddresses(dir = APP): string[] {
  return readdirSync(dir, { withFileTypes: true }).filter((entry) => entry.isDirectory()).flatMap((entry) => {
    const path = join(dir, entry.name);
    const address = `/${relative(APP, path).split("/").filter((part) => !/^\(.*\)$/.test(part)).join("/")}`;
    return [...(entry.name.startsWith("[") ? [address] : []), ...dynamicAddresses(path)];
  });
}
const addresses = dynamicAddresses();
const planted = (address: string) =>
  // A catch-all holds a file name, which may have a space. A single segment ends at the next space.
  address.includes("[...") ? "Jane canary letter.md" : "canaryAbC123";

describe("dynamic addresses of the app", () => {
  it("finds them, and every exemption still names one", () => {
    expect(addresses).toContain("/invite/[token]");
    expect(addresses).toContain("/dashboard/kb/[...path]");
    expect(Object.keys(EXEMPT).filter((address) => !addresses.includes(address))).toEqual([]);
  });

  it.each(addresses.filter((address) => !(address in EXEMPT)))("%s is cleaned", (address) => {
    const real = address.replace(/\[[^\]]+\]/g, planted(address));
    for (const text of [real, `GET https://app.soleur.ai${real}`]) {
      expect(scrubString(text)).not.toMatch(/canary|Jane|letter/);
    }
  });

  // The server compares from the start of the path, so it needs its own entry for each token address.
  it.each(addresses.filter((address) => address.endsWith("[token]")))("%s is cleaned on the server", (address) => {
    expect(reduceTokenPath(address.replace("[token]", "canaryAbC123"))).not.toContain("canary");
  });
});

// The import gate starts from `app/` and `components/`, so it does not see this file. A value import from
// `server/` here would put server code into the script that every page loads.
describe("the start file and what it imports", () => {
  const importsOf = (file: string) =>
    [...readFileSync(file, "utf8").matchAll(/^(?:(?:import|export)\s+(?!type\b)[^;"]*?from|import)\s*"([^"]+)"|\bimport\(\s*"([^"]+)"/gm)].map((m) => m[1] ?? m[2]);

  it("reaches no server module", () => {
    const queue = [join(ROOT, "instrumentation-client.ts")];
    const seen = new Set<string>();
    const outside: string[] = [];
    for (let file = queue.shift(); file; file = queue.shift()) {
      if (seen.has(file)) continue;
      seen.add(file);
      for (const name of importsOf(file)) {
        const base = name.startsWith("@/") ? join(ROOT, name.slice(2)) : name.startsWith(".") ? resolve(file, "..", name) : null;
        if (!base) outside.push(name);
        else queue.push([`${base}.ts`, `${base}.tsx`, join(base, "index.ts")].find(existsSync) ?? `unresolved: ${base}`);
      }
    }
    const files = [...seen].map((file) => relative(ROOT, file));
    expect(files).toContain("lib/client-observability.ts");
    expect(files.filter((file) => file.startsWith("server/"))).toEqual([]);
    expect([...new Set(outside)]).toEqual(["@sentry/nextjs"]);
  });
});
