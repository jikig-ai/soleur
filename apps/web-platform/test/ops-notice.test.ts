import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

const { mockSend, mockGetResend } = vi.hoisted(() => {
  const mockSend = vi.fn();
  return {
    mockSend,
    mockGetResend: vi.fn(() => ({ emails: { send: mockSend } })),
  };
});

vi.mock("@/server/notifications", () => ({
  getResend: mockGetResend,
}));

import { sendBetaApplicationOpsNotice } from "@/server/ops-notice";

describe("sendBetaApplicationOpsNotice", () => {
  const origApiKey = process.env.RESEND_API_KEY;
  const origFrom = process.env.OPS_EMAIL_FROM;
  const origTo = process.env.OPS_EMAIL_TO;

  beforeEach(() => {
    vi.clearAllMocks();
    process.env.RESEND_API_KEY = "re_test_key";
    delete process.env.OPS_EMAIL_FROM;
    delete process.env.OPS_EMAIL_TO;
    mockSend.mockResolvedValue({ data: { id: "email-1" }, error: null });
  });

  afterEach(() => {
    if (origApiKey === undefined) delete process.env.RESEND_API_KEY;
    else process.env.RESEND_API_KEY = origApiKey;
    if (origFrom === undefined) delete process.env.OPS_EMAIL_FROM;
    else process.env.OPS_EMAIL_FROM = origFrom;
    if (origTo === undefined) delete process.env.OPS_EMAIL_TO;
    else process.env.OPS_EMAIL_TO = origTo;
  });

  test("returns resend_unconfigured without calling getResend when RESEND_API_KEY is missing or blank", async () => {
    delete process.env.RESEND_API_KEY;
    expect(await sendBetaApplicationOpsNotice()).toEqual({
      ok: false,
      code: "resend_unconfigured",
    });
    expect(mockGetResend).not.toHaveBeenCalled();

    process.env.RESEND_API_KEY = "   ";
    expect(await sendBetaApplicationOpsNotice()).toEqual({
      ok: false,
      code: "resend_unconfigured",
    });
    expect(mockGetResend).not.toHaveBeenCalled();
  });

  test("sends fixed-text zero-PII email with default ops addresses", async () => {
    const res = await sendBetaApplicationOpsNotice();
    expect(res).toEqual({ ok: true });
    expect(mockGetResend).toHaveBeenCalledTimes(1);
    expect(mockSend).toHaveBeenCalledWith({
      from: "Soleur Ops <ops@soleur.ai>",
      to: ["ops@jikigai.com"],
      subject: "1 new Beta Tester application",
      text: "1 new Beta Tester application has been submitted. Review it in Supabase Studio (public.beta_applications).",
    });
  });

  test("honors OPS_EMAIL_FROM and OPS_EMAIL_TO overrides and falls back on blank strings", async () => {
    process.env.OPS_EMAIL_FROM = "Custom Ops <custom@soleur.ai>";
    process.env.OPS_EMAIL_TO = "team@jikigai.com";
    expect(await sendBetaApplicationOpsNotice()).toEqual({ ok: true });
    expect(mockSend).toHaveBeenLastCalledWith(
      expect.objectContaining({
        from: "Custom Ops <custom@soleur.ai>",
        to: ["team@jikigai.com"],
      }),
    );

    process.env.OPS_EMAIL_FROM = "   ";
    process.env.OPS_EMAIL_TO = "";
    expect(await sendBetaApplicationOpsNotice()).toEqual({ ok: true });
    expect(mockSend).toHaveBeenLastCalledWith(
      expect.objectContaining({
        from: "Soleur Ops <ops@soleur.ai>",
        to: ["ops@jikigai.com"],
      }),
    );
  });

  test("returns error.name only when Resend returns an error object (never leaks error.message)", async () => {
    mockSend.mockResolvedValue({
      data: null,
      error: { name: "rate_limit_exceeded", message: "too many requests for sensitive-detail" },
    });
    const res = await sendBetaApplicationOpsNotice();
    expect(res).toEqual({ ok: false, code: "rate_limit_exceeded" });
  });

  test("catches thrown errors and returns err.name or resend_throw without throwing", async () => {
    const err = new TypeError("socket hang up");
    mockSend.mockRejectedValue(err);
    expect(await sendBetaApplicationOpsNotice()).toEqual({
      ok: false,
      code: "TypeError",
    });

    mockSend.mockRejectedValue("plain string throw");
    expect(await sendBetaApplicationOpsNotice()).toEqual({
      ok: false,
      code: "resend_throw",
    });
  });

  test("returns resend_timeout when Resend stalls past timeoutMs", async () => {
    mockSend.mockImplementation(() => new Promise(() => {}));
    const res = await sendBetaApplicationOpsNotice(25);
    expect(res).toEqual({ ok: false, code: "resend_timeout" });
  });
});
