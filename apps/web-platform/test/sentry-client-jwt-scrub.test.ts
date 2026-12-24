import { describe, it, expect } from "vitest";
import { scrubEvent, scrubString } from "@/instrumentation-client";

function fakeJwt(): string {
  // 3 dot-separated base64url segments, eyJ-prefixed (matches validator output).
  return "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJvbGUiOiJhbm9uIn0.fake-signature"; // gitleaks:allow # issue:#3194 synthesized JWT (fake-signature literal) for scrubber test
}

describe("instrumentation-client scrubEvent, JWTs", () => {
  it("scrubs JWTs from event.message", () => {
    const event = { message: `boom (preview: ${fakeJwt()})` } as never;
    const out = scrubEvent(event) as { message?: string };
    expect(out.message).not.toContain("eyJ");
    expect(out.message).toContain("<jwt-redacted>");
  });

  it("scrubs JWTs from exception.values[*].value", () => {
    const event = {
      exception: {
        values: [
          { value: `NEXT_PUBLIC_SUPABASE_ANON_KEY iss="x" (preview: ${fakeJwt()})` },
        ],
      },
    } as never;
    const out = scrubEvent(event) as {
      exception?: { values?: Array<{ value?: string }> };
    };
    const value = out.exception?.values?.[0]?.value;
    expect(value).not.toContain("eyJ");
    expect(value).toContain("<jwt-redacted>");
  });

  it.each([
    [`a.${fakeJwt()} b`, "a.<jwt-redacted> b"],
    [`token=${fakeJwt()}.`, "token=<jwt-redacted>."],
    [`x${fakeJwt()}, y`, "x<jwt-redacted>, y"],
    ["eyJonly.two and eyJ.a.b", "eyJonly.two and eyJ.a.b"],
    ["file.min.js 1.2.3", "file.min.js 1.2.3"],
  ])("%j becomes %j", (input, expected) => {
    expect((scrubEvent({ message: input } as never) as { message: string }).message).toBe(expected);
  });

  it("leaves events without JWT-shaped strings unchanged", () => {
    const event = {
      message: "plain error",
      exception: { values: [{ value: "stack frame text" }] },
    } as never;
    const out = scrubEvent(event) as {
      message?: string;
      exception?: { values?: Array<{ value?: string }> };
    };
    expect(out.message).toBe("plain error");
    expect(out.exception?.values?.[0]?.value).toBe("stack frame text");
  });
});

describe("instrumentation-client scrubEvent, emails", () => {
  // Supabase auth errors (verifyOtp/signInWithOtp) carry the user's email in
  // error.message; reportSilentFallback forwards the raw error to
  // captureException, so the email lands in exception.values[*].value. This is
  // the residual PII vector the `extra`-level discipline does not cover.
  it("scrubs email addresses from exception.values[*].value", () => {
    const event = {
      exception: {
        values: [{ value: "rate limited for ops@jikigai.com" }],
      },
    } as never;
    const out = scrubEvent(event) as {
      exception?: { values?: Array<{ value?: string }> };
    };
    const value = out.exception?.values?.[0]?.value;
    expect(value).not.toContain("ops@jikigai.com");
    expect(value).toContain("<email-redacted>");
  });

  // The SDK writes an element as the whole value of a field, so these texts start with it.
  it.each([
    '[HTMLElement: body > button[aria-label="Open Jane Example.pdf"] > span]',
    '[HTMLElement: button[aria-label="Jane Example"]]',
    '[HTMLElement: button[aria-label="Jane Example',
    '[HTMLElement: button[aria-label="a]] Jane Example"]]',
    '[HTMLElement: button[aria-label="a]] Jane Example',
    '[HTMLElement: button[aria-label="a]"] > a[title="Jane Example"] > span] Jane',
    "[HTMLElement: div > sp",
  ])("keeps nothing of %j", (text) => {
    expect(scrubString(text)).toBe("[HTMLElement]");
    expect(scrubString(`clicked ${text}`)).toBe("clicked [HTMLElement]");
  });

  it("keeps the text around an element without labels", () => {
    expect(scrubString("[HTMLElement: div > button] was not found")).toBe("[HTMLElement] was not found");
    expect(scrubString('the "a" of [HTMLElement: div] was not found')).toBe('the "a" of [HTMLElement] was not found');
    expect(scrubString("[HTMLElement: div] or [HTMLElement: a] was not found")).toBe("[HTMLElement] was not found");
    expect(scrubString("from [HTMLElement: a] to [HTMLElement: b > sp")).toBe("from [HTMLElement]");
  });

  it("drops an element label that was cut off before its closing bracket", () => {
    expect(scrubString('clicked [HTMLElement: button[aria-label="Jane Example')).toBe("clicked [HTMLElement]");
    expect(scrubString('clicked [HTMLElement: button[aria-label="Open"][title="Jane Example')).toBe("clicked [HTMLElement]");
    expect(scrubString("clicked [HTMLElement: div > button] twice")).toBe("clicked [HTMLElement] twice");
    expect(scrubString('from [HTMLElement: a[title="x"]] to [HTMLElement: button[aria-label="Jane Example')).toBe("from [HTMLElement]");
  });

  it("scrubs email addresses from event.message", () => {
    const event = { message: "no account for user@example.co.uk" } as never;
    const out = scrubEvent(event) as { message?: string };
    expect(out.message).not.toContain("user@example.co.uk");
    expect(out.message).toContain("<email-redacted>");
  });

  it("leaves events without email-shaped strings unchanged", () => {
    const event = { message: "verifyOtp failed: status 429" } as never;
    const out = scrubEvent(event) as { message?: string };
    expect(out.message).toBe("verifyOtp failed: status 429");
  });

  it("finds any letter and the encoded sign, and leaves package names alone", () => {
    const message = (text: string) => scrubEvent({ message: text } as never as { message: string }).message;
    expect(message("no account for josé@example.com here")).toBe("no account for <email-redacted> here");
    expect(message("GET /members/a%40example.com")).toBe("GET /members/<email-redacted>");
    expect(message("at node_modules/@sentry/core/index.js")).toBe("at node_modules/@sentry/core/index.js");
  });
});

describe("instrumentation-client scrubEvent, addresses", () => {
  const message = (text: string) => scrubEvent({ message: text } as never as { message: string }).message;

  it.each([
    ["React error #418; why?", "React error #418; why?"],
    ["https://a.example/x?b=c failed", "https://a.example/x failed"],
    ["/login#access=1 and /cb?code=2", "/login and /cb"],
    ["bad ?code=abc", "bad "],
    ["/invite/one /shared/two", "/invite/<token> /shared/<token>"],
    ["/api/kb/share/three", "/api/kb/share/<token>"],
    ["next=%2Finvite%2Ffour", "next=%2Finvite%2F<token>"],
    ["/api/kb/content/a b?c.md\nnext line", "/api/kb/content/<path>\nnext line"],
  ])("%j becomes %j", (input, expected) => {
    expect(message(input)).toBe(expected);
    // A cleaned text must stay as it is when it is cleaned again.
    expect(message(expected)).toBe(expected);
  });

  // Slower than linear means seconds here, on the main thread of the page. Linear means milliseconds.
  it.each(["a", "/?", "eyJ", "eyJa.", "[HTMLElement:", "%25", "@", "/shared/"])("stays fast on a long run of %j", (unit) => {
    const start = performance.now();
    message(unit.repeat(300_000 / unit.length));
    expect(performance.now() - start).toBeLessThan(2_000);
  });
});
