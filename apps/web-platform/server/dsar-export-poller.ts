export function startDsarExportPoller(
  intervalMs: number,
  processOne: () => Promise<void>,
  reportFailure: (error: unknown) => void,
): { stop: () => Promise<void> } {
  let active: Promise<void> | undefined;

  const timer = setInterval(() => {
    if (active) return;
    active = Promise.resolve()
      .then(processOne)
      .catch(reportFailure)
      .finally(() => { active = undefined; });
  }, intervalMs);
  timer.unref();

  return {
    async stop() {
      clearInterval(timer);
      await active;
    },
  };
}
