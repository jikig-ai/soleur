// Counts the threads of `openPdf` that are ended.
//
// `terminate` is shared by every thread of the process, and the logger has some of its own: each fresh import of it starts one, which is
// ended when its memory is cleaned up, at any moment.

import { Worker } from "node:worker_threads";

import { vi } from "vitest";

export function watchPdfThreads() {
  const terminate = Worker.prototype.terminate;
  const watch = {
    ended: 0,
    /** Takes the place of the end of the next thread. */
    insteadOfNextEnd: undefined as ((thread: Worker) => Promise<number>) | undefined,
  };
  vi.spyOn(Worker.prototype, "terminate").mockImplementation(function (this: Worker) {
    // The limit is the mark of our threads.
    if (this.resourceLimits?.maxOldGenerationSizeMb !== 256) return terminate.call(this);
    watch.ended += 1;
    const instead = watch.insteadOfNextEnd;
    watch.insteadOfNextEnd = undefined;
    return instead ? instead(this) : terminate.call(this);
  });
  return watch;
}
