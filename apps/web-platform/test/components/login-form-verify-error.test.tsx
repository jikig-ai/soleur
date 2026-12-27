import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";

// Bug: ops@jikigai.com — a correct OTP code was rejected with the dead-end
// "Something went wrong" after a long wait. Root cause: the verify error path
// mapped only freetext message regexes, so a structured `over_request_rate_limit`
// / HTTP 429 (and any 5xx/transport) fell through to the generic message. The
// fix routes the structured error through `mapSupabaseAuthError`, which keys on
// `code`/`status` first. These tests assert the rendered alert shows recoverable
// copy — never "Something went wrong" — for both the resolved-error and the
// thrown-error (transport) paths.

const searchParamsHolder: { current: URLSearchParams } = {
  current: new URLSearchParams(),
};

vi.mock("next/navigation", () => ({
  useSearchParams: () => searchParamsHolder.current,
  useRouter: () => ({ push: vi.fn(), replace: vi.fn() }),
}));

// Per-test handle so each test can supply its own verifyOtp behavior.
const authMock: {
  signInWithOtp: ReturnType<typeof vi.fn>;
  verifyOtp: ReturnType<typeof vi.fn>;
} = {
  signInWithOtp: vi.fn(),
  verifyOtp: vi.fn(),
};

vi.mock("@/lib/supabase/client", () => ({
  createClient: () => ({ auth: authMock }),
}));

const reportSilentFallback = vi.fn();
vi.mock("@/lib/client-observability", () => ({
  reportSilentFallback: (...args: unknown[]) => reportSilentFallback(...args),
}));

vi.mock("@/components/auth/oauth-buttons", () => ({
  OAuthButtons: () => null,
}));

import { LoginForm } from "@/components/auth/login-form";
import SignupPage from "@/app/(auth)/signup/page";

const RATE_LIMIT_COPY = /too many attempts right now/i;
const UNAVAILABLE_COPY = /temporarily unavailable/i;
const CONNECTION_COPY = /couldn't reach the sign-in service/i;
const GENERIC_COPY = /something went wrong/i;

async function advanceToVerifyScreen() {
  render(<LoginForm />);
  // Step 1: send the OTP (resolves with no error → verify screen renders).
  authMock.signInWithOtp.mockResolvedValue({ error: null });
  fireEvent.change(screen.getByPlaceholderText("you@example.com"), {
    target: { value: "ops@jikigai.com" },
  });
  fireEvent.click(screen.getByRole("button", { name: /send sign-in code/i }));

  // Step 2: the verify screen (otp input) appears.
  const otpInput = await screen.findByPlaceholderText("000000");
  fireEvent.change(otpInput, { target: { value: "997473" } });
  return otpInput;
}

describe("LoginForm verifyOtp error mapping", () => {
  beforeEach(() => {
    searchParamsHolder.current = new URLSearchParams();
    authMock.signInWithOtp = vi.fn();
    authMock.verifyOtp = vi.fn();
    reportSilentFallback.mockClear();
  });

  it("renders recoverable rate-limit copy (NOT 'Something went wrong') when verifyOtp REJECTS with a 429", async () => {
    await advanceToVerifyScreen();
    // Transport-style throw carrying the structured 429 shape.
    authMock.verifyOtp.mockRejectedValue({
      name: "AuthApiError",
      code: "over_request_rate_limit",
      status: 429,
      message: "Request rate limit reached",
    });

    fireEvent.click(screen.getByRole("button", { name: /sign in/i }));

    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toMatch(RATE_LIMIT_COPY);
    expect(alert.textContent).not.toMatch(GENERIC_COPY);
  });

  it("renders recoverable rate-limit copy when verifyOtp RESOLVES with a 429 error", async () => {
    await advanceToVerifyScreen();
    authMock.verifyOtp.mockResolvedValue({
      error: {
        name: "AuthApiError",
        code: "over_request_rate_limit",
        status: 429,
        message: "Request rate limit reached",
      },
    });

    fireEvent.click(screen.getByRole("button", { name: /sign in/i }));

    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toMatch(RATE_LIMIT_COPY);
    expect(alert.textContent).not.toMatch(GENERIC_COPY);
  });

  it("renders temporarily-unavailable copy when verifyOtp resolves with a 5xx (hook/server failure)", async () => {
    await advanceToVerifyScreen();
    authMock.verifyOtp.mockResolvedValue({
      error: { name: "AuthApiError", status: 500, message: "internal error" },
    });

    fireEvent.click(screen.getByRole("button", { name: /sign in/i }));

    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toMatch(UNAVAILABLE_COPY);
    expect(alert.textContent).not.toMatch(GENERIC_COPY);
  });

  it("renders connection-failure copy when verifyOtp REJECTS with a status-less transport error", async () => {
    await advanceToVerifyScreen();
    authMock.verifyOtp.mockRejectedValue({
      name: "TypeError",
      message: "Failed to fetch",
    });

    fireEvent.click(screen.getByRole("button", { name: /sign in/i }));

    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toMatch(CONNECTION_COPY);
    expect(alert.textContent).not.toMatch(GENERIC_COPY);
  });

  it("keeps the Sentry `extra` free of the raw error.message (only enum/int fields)", async () => {
    // NOTE: this asserts the `extra` bag is PII-free. The raw error object is
    // still forwarded to Sentry.captureException, so the message-borne email is
    // scrubbed at the beforeSend layer — that scrub is covered by
    // test/sentry-client-jwt-scrub.test.ts (the "emails" cases). Here we only
    // guarantee no PII is added to the structured extra payload.
    await advanceToVerifyScreen();
    authMock.verifyOtp.mockResolvedValue({
      error: {
        name: "AuthApiError",
        code: "unexpected_failure",
        status: 500,
        message: "could not verify ops@jikigai.com",
      },
    });

    fireEvent.click(screen.getByRole("button", { name: /sign in/i }));

    await waitFor(() => expect(reportSilentFallback).toHaveBeenCalled());
    const [, options] = reportSilentFallback.mock.calls[0] as [
      unknown,
      { extra?: Record<string, unknown> },
    ];
    expect(options.extra?.status).toBe(500);
    expect(options.extra).not.toHaveProperty("message");
  });
});

// Condition C10 of #14616: a mistyped code is ordinary use, and nobody is signed in at that point.
const ANSWERS: Array<[string, Record<string, unknown>, boolean]> = [
  ["an expired or wrong code", { code: "otp_expired", status: 403, message: "Token has expired or is invalid" }, false],
  ["the older text for a wrong code", { status: 400, message: "Invalid OTP" }, false],
  ["the older text for an expired code", { status: 400, message: "Token has expired" }, false],
  ["a rate limit by status", { status: 429, message: "slow down" }, false],
  ["a rate limit by code", { code: "over_request_rate_limit", message: "limit" }, false],
  ["one person's mail limit", { code: "over_email_send_rate_limit", status: 429, message: "For security purposes, you can only request this after 42 seconds." }, false],
  // The service has one counter for all mail and this text for it: nobody can sign in by mail until it recovers.
  ["the mail limit of the whole project, older answer", { status: 400, message: "Email rate limit exceeded" }, true],
  ["the mail limit of the whole project", { code: "over_email_send_rate_limit", status: 429, message: "email rate limit exceeded" }, true],
  ["a server fault", { status: 500, message: "internal error" }, true],
  ["a server fault that quotes an expected text", { code: "otp_expired", status: 503, message: "Invalid OTP" }, true],
  ["a network failure", { name: "TypeError", message: "Failed to fetch" }, true],
  ["an unknown answer", { code: "new_code", status: 400, message: "something new" }, true],
];

describe("which sign-in answers are reported", () => {
  beforeEach(() => {
    searchParamsHolder.current = new URLSearchParams();
    authMock.signInWithOtp = vi.fn();
    authMock.verifyOtp = vi.fn();
    reportSilentFallback.mockClear();
  });

  it.each(ANSWERS)("verifying: %s", async (_name, error, reported) => {
    await advanceToVerifyScreen();
    authMock.verifyOtp.mockResolvedValue({ error });
    fireEvent.click(screen.getByRole("button", { name: /sign in/i }));
    await screen.findByRole("alert");
    expect(reportSilentFallback).toHaveBeenCalledTimes(reported ? 1 : 0);
  });

  it.each(ANSWERS)("asking for a code: %s", async (_name, error, reported) => {
    render(<LoginForm />);
    authMock.signInWithOtp.mockResolvedValue({ error });
    fireEvent.change(screen.getByPlaceholderText("you@example.com"), { target: { value: "a@example.test" } });
    fireEvent.click(screen.getByRole("button", { name: /send sign-in code/i }));
    await screen.findByRole("alert");
    expect(reportSilentFallback).toHaveBeenCalledTimes(reported ? 1 : 0);
  });

  // On the sign-up form this answer means that sign-ups are switched off. Nobody expects that, so it is
  // reported. The login form handles the same answer itself.
  it("asking for a code on the sign-up form: sign-ups are switched off", async () => {
    render(<SignupPage />);
    authMock.signInWithOtp.mockResolvedValue({ error: { status: 400, message: "Signups not allowed for otp" } });
    fireEvent.change(screen.getByPlaceholderText(/you@example.com/i), { target: { value: "a@example.test" } });
    fireEvent.click(screen.getByRole("checkbox"));
    fireEvent.click(screen.getByRole("button", { name: /send verification code/i }));
    await screen.findByRole("alert");
    expect(reportSilentFallback).toHaveBeenCalledTimes(1);
  });
});
