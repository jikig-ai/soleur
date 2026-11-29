import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { startDsarExportPoller } from "../server/dsar-export-poller";

const intervalMs = 5_000;

describe("DSAR export poller", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it("keeps one claim active and drains it before stopping", async () => {
    const active = Promise.withResolvers<void>();
    const processOne = vi.fn(() => active.promise);
    const reportFailure = vi.fn();
    const worker = startDsarExportPoller(intervalMs, processOne, reportFailure);

    await vi.advanceTimersByTimeAsync(intervalMs * 3);
    expect(processOne).toHaveBeenCalledTimes(1);

    const drained = vi.fn();
    const stopped = worker.stop().then(drained);
    await vi.advanceTimersByTimeAsync(intervalMs * 2);
    expect(processOne).toHaveBeenCalledTimes(1);
    expect(drained).not.toHaveBeenCalled();

    active.resolve();
    await stopped;
    await worker.stop();
    await vi.advanceTimersByTimeAsync(intervalMs);
    expect(drained).toHaveBeenCalledTimes(1);
    expect(processOne).toHaveBeenCalledTimes(1);
    expect(reportFailure).not.toHaveBeenCalled();

    const restarted = startDsarExportPoller(intervalMs, processOne, reportFailure);
    await vi.advanceTimersByTimeAsync(intervalMs);
    await restarted.stop();
    expect(processOne).toHaveBeenCalledTimes(2);
  });

  it("reports a failed claim attempt and polls again", async () => {
    const failure = new Error("Synthetic claim failure");
    const processOne = vi.fn<() => Promise<void>>()
      .mockRejectedValueOnce(failure)
      .mockResolvedValueOnce(undefined);
    const reportFailure = vi.fn();
    const worker = startDsarExportPoller(intervalMs, processOne, reportFailure);

    await vi.advanceTimersByTimeAsync(intervalMs * 2);
    await worker.stop();
    expect(reportFailure).toHaveBeenCalledExactlyOnceWith(failure);
    expect(processOne).toHaveBeenCalledTimes(2);
  });
});
