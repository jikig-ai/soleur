import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Dispatch supabase.rpc(name, args) by RPC name so acquire/touch/release are
// each independently programmable. Default: acquire→held(gen 7), touch→held,
// release→ok. Partial mock keeps every other export of the service module real.
const acquireResult = { value: { data: [{ host_id: "h1", lease_generation: 7 }], error: null } };
const touchResult = { value: { data: 1, error: null } };
const rpc = vi.fn((name: string) => {
  if (name === "acquire_worktree_lease") return Promise.resolve(acquireResult.value);
  if (name === "touch_worktree_lease") return Promise.resolve(touchResult.value);
  if (name === "release_worktree_lease") return Promise.resolve({ data: null, error: null });
  throw new Error(`unexpected rpc: ${name}`);
});
vi.mock("@/lib/supabase/service", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/supabase/service")>()),
  createServiceClient: () => ({ rpc }),
}));

import {
  acquireAndHoldWorktreeLease,
  WORKTREE_LEASE_HEARTBEAT_MS,
  MAX_CONSECUTIVE_TOUCH_MISSES,
  __test_only__,
} from "@/server/worktree-write-lease";

// Advance enough fake time for N heartbeat beats to fire + their touch promises
// to settle.
const beats = (n: number) =>
  vi.advanceTimersByTimeAsync(WORKTREE_LEASE_HEARTBEAT_MS * n + 10);

const rpcNames = () => rpc.mock.calls.map((c) => c[0]);

beforeEach(() => {
  vi.useFakeTimers();
  __test_only__.clearHeldLeases();
  rpc.mockClear();
  acquireResult.value = { data: [{ host_id: "h1", lease_generation: 7 }], error: null };
  touchResult.value = { data: 1, error: null };
});
afterEach(() => {
  vi.useRealTimers();
  __test_only__.clearHeldLeases();
});

describe("acquireAndHoldWorktreeLease (#5274 PR B steps 7-9)", () => {
  it("acquires, returns the fencing generation, and registers for the SIGTERM drain", async () => {
    const onLost = vi.fn();
    const handle = await acquireAndHoldWorktreeLease("ws", "primary", "h1", onLost);

    expect(handle).not.toBeNull();
    expect(handle!.leaseGeneration).toBe(7);
    expect(__test_only__.heldLeaseCount()).toBe(1);
    expect(onLost).not.toHaveBeenCalled();
  });

  it("returns null and does NOT register when another host holds the lease (fail-closed)", async () => {
    acquireResult.value = { data: [], error: null }; // [] = live lease held elsewhere
    const handle = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());

    expect(handle).toBeNull();
    expect(__test_only__.heldLeaseCount()).toBe(0);
  });

  it("heartbeats on the cadence and keeps holding while touch succeeds (onLost silent)", async () => {
    const onLost = vi.fn();
    await acquireAndHoldWorktreeLease("ws", "primary", "h1", onLost);

    await vi.advanceTimersByTimeAsync(WORKTREE_LEASE_HEARTBEAT_MS * 2 + 10);

    expect(rpcNames().filter((n) => n === "touch_worktree_lease").length).toBe(2);
    expect(onLost).not.toHaveBeenCalled();
    expect(__test_only__.heldLeaseCount()).toBe(1);
  });

  it(`fires onLost once after ${MAX_CONSECUTIVE_TOUCH_MISSES} consecutive misses, stops the heartbeat, and unregisters`, async () => {
    const onLost = vi.fn();
    await acquireAndHoldWorktreeLease("ws", "primary", "h1", onLost);

    touchResult.value = { data: 0, error: null }; // reclaimed by another host

    // One miss short of the threshold: still held, no abort.
    await beats(MAX_CONSECUTIVE_TOUCH_MISSES - 1);
    expect(onLost).not.toHaveBeenCalled();
    expect(__test_only__.heldLeaseCount()).toBe(1);

    // The threshold-tripping miss: loss declared.
    await beats(1);
    expect(onLost).toHaveBeenCalledTimes(1);
    expect(__test_only__.heldLeaseCount()).toBe(0);

    // Heartbeat is stopped: further time issues no more touches.
    const touchesAfterLoss = rpcNames().filter((n) => n === "touch_worktree_lease").length;
    await beats(2);
    expect(rpcNames().filter((n) => n === "touch_worktree_lease").length).toBe(touchesAfterLoss);
    expect(onLost).toHaveBeenCalledTimes(1);
  });

  it("tolerates a transient touch miss followed by recovery (no spurious onLost)", async () => {
    const onLost = vi.fn();
    await acquireAndHoldWorktreeLease("ws", "primary", "h1", onLost);

    // One failed beat (transient DB blip) then a good beat resets the counter.
    touchResult.value = { data: 0, error: null };
    await beats(1);
    touchResult.value = { data: 1, error: null };
    await beats(1);
    // Even a long run of good beats afterward must not abort.
    await beats(MAX_CONSECUTIVE_TOUCH_MISSES + 2);

    expect(onLost).not.toHaveBeenCalled();
    expect(__test_only__.heldLeaseCount()).toBe(1);
  });

  it("release() stops the heartbeat, unregisters, frees the row, and is idempotent", async () => {
    const handle = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());

    await handle!.release();
    expect(rpcNames().filter((n) => n === "release_worktree_lease").length).toBe(1);
    expect(__test_only__.heldLeaseCount()).toBe(0);

    await handle!.release(); // idempotent — no second RPC
    expect(rpcNames().filter((n) => n === "release_worktree_lease").length).toBe(1);

    // No heartbeat fires after release.
    await vi.advanceTimersByTimeAsync(WORKTREE_LEASE_HEARTBEAT_MS * 2);
    expect(rpcNames().filter((n) => n === "touch_worktree_lease").length).toBe(0);
  });

  it("release() after an observed loss is suppressed (the reclaimer's row is never stomped)", async () => {
    const handle = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());

    touchResult.value = { data: 0, error: null };
    await beats(MAX_CONSECUTIVE_TOUCH_MISSES); // reach the loss threshold

    await handle!.release();
    expect(rpcNames().filter((n) => n === "release_worktree_lease").length).toBe(0);
  });

  // #14696 — a session end that waits for a token retry can release late, after the same user reopened the chat on this
  // host. The reopened session keeps the row and its generation, so the old handle's release would end a live lease.
  const releases = () => rpcNames().filter((n) => n === "release_worktree_lease").length;

  // #14806 — a turn that is refused after its Query closed drops the record of a detached lease; the row expires by itself.
  it("release() after detach() does not free the row", async () => {
    const handle = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());
    handle!.detach();
    await handle!.release();
    expect(releases()).toBe(0);
    expect(__test_only__.heldLeaseCount()).toBe(0);
  });

  it("release() leaves the row alone while another handle here holds the same lease; the last one frees it", async () => {
    const older = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());
    const newer = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());

    await older!.release();
    expect(releases()).toBe(0);
    expect(__test_only__.heldLeaseCount()).toBe(1);

    await newer!.release();
    expect(releases()).toBe(1);
    expect(__test_only__.heldLeaseCount()).toBe(0);
  });

  it("release() still frees the row when the other live handle has another generation or worktree", async () => {
    const older = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());
    await acquireAndHoldWorktreeLease("ws", "other", "h1", vi.fn());
    acquireResult.value = { data: [{ host_id: "h1", lease_generation: 8 }], error: null };
    await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());

    await older!.release();
    expect(releases()).toBe(1);
  });

  it("release() compares workspace ids without regard to case", async () => {
    const older = await acquireAndHoldWorktreeLease("WS", "primary", "h1", vi.fn());
    await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());
    await older!.release();
    expect(releases()).toBe(0);
  });

  // The custom server bundle and the Next.js bundle each load their own copy of this module in one Node process.
  it("two copies of the module share the held leases: no early release, and one drain frees both", async () => {
    vi.resetModules();
    const other = await import("@/server/worktree-write-lease");
    expect(other.acquireAndHoldWorktreeLease).not.toBe(acquireAndHoldWorktreeLease);

    const here = await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());
    const there = await other.acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());
    expect(__test_only__.heldLeaseCount()).toBe(2); // a second token counter would hand out the first one's token

    await here!.release();
    expect(releases()).toBe(0);
    await there!.release();
    expect(releases()).toBe(1);

    await acquireAndHoldWorktreeLease("ws", "primary", "h1", vi.fn());
    await other.releaseAllHeldLeases();
    expect(releases()).toBe(2);
    expect(__test_only__.heldLeaseCount()).toBe(0);
  });
});
