// #11637 PR-3b2 (CLO L6, L22, L30): the only parts of a caught error the cleanup and dispatcher fault events send are its errno
// name (`errnoCode`) and a closed error class (`errorClass`): never the message, the name or the constructor's name.
// Synthesized values only.
import { describe, expect, it } from "vitest";

import { errnoCode, errorClass } from "@/server/errno-code";

const PATH = "/srv/workspaces/acme-0000/conversation-0000/.git/config";

describe("errnoCode", () => {
  it("returns an errno-shaped code", () => {
    expect(errnoCode(Object.assign(new Error("x"), { code: "EACCES" }))).toBe("EACCES");
    expect(errnoCode(Object.assign(new Error("x"), { code: "ERR_FS_EISDIR" }))).toBe("ERR_FS_EISDIR");
  });
  it("refuses a code that is not errno-shaped (a path, lower case, too long, not a string)", () => {
    expect(errnoCode(Object.assign(new Error("x"), { code: PATH }))).toBeNull();
    expect(errnoCode(Object.assign(new Error("x"), { code: "eacces" }))).toBeNull();
    expect(errnoCode(Object.assign(new Error("x"), { code: "E".repeat(33) }))).toBeNull();
    expect(errnoCode(Object.assign(new Error("x"), { code: 13 }))).toBeNull();
  });
  it("is null for a throw that is not an error object", () => {
    expect(errnoCode(undefined)).toBeNull();
    expect(errnoCode(null)).toBeNull();
    expect(errnoCode("EACCES")).toBeNull();
  });
});

describe("errorClass (CLO L30)", () => {
  class SystemError extends Error {}
  it("maps the built-in classes to their literal", () => {
    expect(errorClass(new TypeError("x"))).toBe("TypeError");
    expect(errorClass(new RangeError("x"))).toBe("RangeError");
    expect(errorClass(new SystemError("x"))).toBe("SystemError");
    expect(errorClass(Object.assign(new Error("x"), { code: "ENOENT" }))).toBe("Error");
  });
  it("an Error subclass of any other name is plain Error; a non-Error throw is other", () => {
    class WorkspaceAcmeError extends Error {}
    expect(errorClass(new WorkspaceAcmeError("x"))).toBe("Error");
    expect(errorClass(new SyntaxError("x"))).toBe("Error");
    expect(errorClass("boom")).toBe("other");
    expect(errorClass(undefined)).toBe("other");
    expect(errorClass(null)).toBe("other");
    expect(errorClass({ name: "TypeError", message: PATH })).toBe("other");
  });
  it("never passes a name, message or constructor name through: a path in any of them yields a literal", () => {
    const named = Object.assign(new Error(PATH), { name: PATH });
    expect(errorClass(named)).toBe("Error");
    const typeNamed = Object.assign(new TypeError(PATH), { name: PATH });
    expect(errorClass(typeNamed)).toBe("TypeError");
    const ctor = { [PATH]: class extends Error {} }[PATH];
    expect(ctor.name).toBe(PATH);
    expect(errorClass(new ctor(PATH))).toBe("Error");
    for (const v of [named, typeNamed, new ctor(PATH)]) expect(["Error", "TypeError", "RangeError", "SystemError", "other"]).toContain(errorClass(v));
  });
  it("a throw whose constructor getter throws is other, never a throw", () => {
    const hostile = Object.create(null, {
      constructor: {
        get() {
          throw new Error("hostile");
        },
      },
    });
    expect(errorClass(hostile)).toBe("other");
  });
});
