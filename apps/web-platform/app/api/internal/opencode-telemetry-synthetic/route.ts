import { timingSafeEqual } from "node:crypto";
import { NextResponse } from "next/server";
import { emitOpencodeTelemetrySyntheticHeartbeat } from "@/server/opencode-telemetry-synthetic-writer";

export const dynamic = "force-dynamic";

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

  const body = (await request.json().catch(() => null)) as {
    correlationId?: unknown;
  } | null;
  const correlationId =
    typeof body?.correlationId === "string" ? body.correlationId.trim() : "";
  if (!correlationId || correlationId.length > 128) {
    return noStoreJson({ error: "Missing or invalid correlationId" }, 400);
  }

  try {
    const result = emitOpencodeTelemetrySyntheticHeartbeat({ correlationId });
    return noStoreJson(result, 202);
  } catch (err) {
    return noStoreJson(
      {
        error: "Failed to record synthetic heartbeat",
        code: (err as { code?: string })?.code ?? "outbox_error",
      },
      503,
    );
  }
}
