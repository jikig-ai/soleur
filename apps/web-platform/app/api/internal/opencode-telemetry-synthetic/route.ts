import { timingSafeEqual } from "node:crypto";
import { NextResponse } from "next/server";
import { reportSilentFallback } from "@/server/observability";
import { OpencodeOutboxFullError } from "@/server/opencode-telemetry-outbox";
import { emitOpencodeTelemetrySyntheticHeartbeat } from "@/server/opencode-telemetry-synthetic-writer";

export const dynamic = "force-dynamic";

const CORRELATION_ID_RE = /^[A-Za-z0-9._:-]{1,128}$/;

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function noStoreJson(body: unknown, status: number) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

function isValidDedicatedToken(authHeader: string | null): boolean {
  const expected = process.env.OPENCODE_TELEMETRY_SYNTHETIC_TOKEN;
  if (!expected || !authHeader || !authHeader.startsWith("Bearer ")) {
    return false;
  }
  const provided = authHeader.slice("Bearer ".length);
  const a = Buffer.from(provided, "utf8");
  const b = Buffer.from(expected, "utf8");
  if (a.length !== b.length || a.length === 0) return false;
  return timingSafeEqual(a, b);
}

/**
 * Thin HTTP adapter to the sole W41 synthetic producer (DS-10 / TS M3).
 *
 * Listed as a narrow exact entry in `lib/routes.ts` `PUBLIC_PATHS` and gated
 * by its own dedicated bearer secret (`OPENCODE_TELEMETRY_SYNTHETIC_TOKEN`).
 * Performs ZERO independent telemetry emission.
 */
export async function POST(request: Request) {
  if (!isValidDedicatedToken(request.headers.get("authorization"))) {
    return noStoreJson({ error: "Unauthorized" }, 401);
  }

  const rawBody: unknown = await request.json().catch(() => null);
  if (!isPlainObject(rawBody)) {
    return noStoreJson({ error: "Invalid request payload" }, 400);
  }
  const correlationId =
    typeof rawBody.correlationId === "string" ? rawBody.correlationId.trim() : "";
  if (!CORRELATION_ID_RE.test(correlationId)) {
    return noStoreJson({ error: "Missing or invalid correlationId" }, 400);
  }

  try {
    const result = emitOpencodeTelemetrySyntheticHeartbeat({ correlationId });
    return noStoreJson(result, 202);
  } catch (err) {
    const code =
      err instanceof OpencodeOutboxFullError
        ? "opencode_outbox_full"
        : "outbox_error";
    reportSilentFallback(null, {
      feature: "opencode-telemetry-outbox",
      op: "synthetic-heartbeat-failed",
      message: "Failed to record synthetic OpenCode telemetry heartbeat",
      extra: { code },
    });
    return noStoreJson(
      {
        error: "Failed to record synthetic heartbeat",
        code,
      },
      503,
    );
  }
}
