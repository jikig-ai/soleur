// Turns the table of contents of a PDF into the list of parts that a question is matched to (#14980).
//
// `extractPdfOutline` (pdf-text-extract.ts) opens the file and gives the entries and the lookup of a page. The rules are here,
// without pdfjs. They come from eleven real books: contents where one entry points to the wrong page, chapters of several hundred
// pages, and contents that cover only the first part of the book.

import { safeSliceUtf16 } from "./prompt-injection-wrap";

/** With fewer entries the contents are most likely only a cover and an index (a scanned PDF). */
export const MIN_OUTLINE_ENTRIES = 3;
/** The whole list goes into the prompt and into each pick. */
export const MAX_OUTLINE_ENTRIES = 150;
/** The last entry must start after this share of the pages. If not, the contents stop early and most questions would go to it. */
const OUTLINE_LAST_START_MIN = 0.5;
/** A longer entry is divided: its text would not fit in one message. */
const MAX_PART_PAGES = 40;
/** Entries on the top level of the file, asked before any of them is looked up: a file can hold any number of them. */
const MAX_RAW_ENTRIES = 2_000;
const MAX_TITLE_CHARS = 256;
const BEFORE_FIRST_ENTRY = "Pages before the first entry";

export interface ChapterIndex {
  title: string;
  /** 1-based, like `endPage`, which is included. */
  startPage: number;
  endPage: number;
  depth: number;
  /** Set when the entry was divided by pages: this is part `n` of `of`. */
  part?: { n: number; of: number };
}

/** An entry as pdfjs gives it. */
export interface OutlineItem {
  title?: unknown;
  dest?: unknown;
  items?: OutlineItem[];
}

export type OutlineRefusal =
  | "no_outline"
  /** Fewer than `MIN_OUTLINE_ENTRIES`. */
  | "outline_too_shallow"
  | "outline_entry_without_page"
  /** See `OUTLINE_LAST_START_MIN`. */
  | "outline_stops_early"
  | "outline_too_long"
  | "outline_out_of_order"
  | "timeout";

export type OutlineList =
  | {
      ok: true;
      outline: ChapterIndex[];
      /** Entries left out because they point to a page out of order. */
      dropped: number;
      /** An entry could not be divided as far as needed: the list was full. */
      full: boolean;
    }
  | { ok: false; reason: OutlineRefusal; dropped: number; /** On the top level of the file. */ entries: number };

export interface OutlineSource {
  numPages: number;
  /** The 0-based page of a destination, or null. */
  pageOf: (dest: unknown) => Promise<number | null>;
  /** Asked after every lookup. True when the time is up. It also gives other work its turn. */
  timeIsUp: () => Promise<boolean>;
}

class TimeIsUp extends Error {}

interface Entry {
  title: string;
  /** 0-based. */
  start: number;
  items: OutlineItem[];
  depth: number;
  part?: { n: number; of: number };
  /**
   * The text goes on to the page on which the next entry starts: sections often end in the middle of a page. False only between two
   * parts that were divided by pages.
   */
  sharesNextStart: boolean;
}

/**
 * Leaves out entries that point further back than the one before them. The earlier of the two is the stray one only when it
 * stands directly before the new one and the new one fits behind the entry before that, or is the first. Null when the entries
 * left out look like the real chapters: an unbroken run of them, on `MIN_OUTLINE_ENTRIES` or more pages, that lies as a whole
 * between two neighbours that were kept, or before the first.
 */
function withoutStrays(entries: readonly Entry[]): { kept: Entry[] | null; dropped: number } {
  const kept: number[] = [];
  const startOf = (i: number) => entries[i].start;
  for (let i = 0; i < entries.length; i++) {
    const last = kept.at(-1);
    if (last === undefined || startOf(i) >= startOf(last)) {
      kept.push(i);
      continue;
    }
    const before = kept.at(-2);
    if (last === i - 1 && (before === undefined || startOf(i) >= startOf(before))) {
      kept.pop();
      kept.push(i);
    }
  }
  const dropped = entries.length - kept.length;

  const isKept = new Set(kept);
  let run: number[] = [];
  for (let i = 0; i <= entries.length; i++) {
    if (i < entries.length && !isKept.has(i)) {
      run.push(startOf(i));
      continue;
    }
    if (new Set(run).size >= MIN_OUTLINE_ENTRIES) {
      const [low, high] = [Math.min(...run), Math.max(...run)];
      const next = kept.findIndex((k) => startOf(k) >= high);
      if (next === 0 || (next > 0 && startOf(kept[next - 1]) <= low)) return { kept: null, dropped };
    }
    run = [];
  }
  return { kept: kept.map((i) => entries[i]), dropped };
}

const shorten = (title: string, chars: number) => safeSliceUtf16(title, Math.max(0, chars));
/** The parent's title gives way when both are too long. */
const under = (parent: string, title: string) => {
  const own = shorten(title, MAX_TITLE_CHARS);
  const room = MAX_TITLE_CHARS - own.length - 3;
  return room > 0 && parent !== "" ? `${shorten(parent, room)} > ${own}` : own;
};
const itemsOf = (item: OutlineItem): OutlineItem[] => (Array.isArray(item.items) ? item.items : []);

/** Entries on the same page become one, with both titles. */
function mergeSamePage(entries: readonly Entry[]): Entry[] {
  const merged: Entry[] = [];
  for (const entry of entries) {
    const last = merged.at(-1);
    if (last?.start !== entry.start) {
      merged.push({ ...entry, items: [...entry.items] });
      continue;
    }
    const titles = [last.title, entry.title].filter((title) => title !== "");
    last.title = shorten([...new Set(titles)].join(" / "), MAX_TITLE_CHARS);
    for (const item of entry.items) last.items.push(item);
  }
  return merged;
}

export async function buildOutline(items: readonly OutlineItem[], source: OutlineSource): Promise<OutlineList> {
  const { numPages } = source;
  let dropped = 0;

  async function lookUp(dest: unknown): Promise<number | null> {
    if (!dest) return null;
    const page = await source.pageOf(dest);
    if (await source.timeIsUp()) throw new TimeIsUp();
    return page;
  }
  /** The entry's page, or that of its first sub-entry that has one. */
  async function startOf(item: OutlineItem): Promise<number | null> {
    const own = await lookUp(item.dest);
    if (own !== null) return own;
    for (const sub of itemsOf(item)) {
      const page = await startOf(sub);
      if (page !== null) return page;
    }
    return null;
  }
  /** Null when one of them has no page. */
  async function resolve(list: readonly OutlineItem[], depth: number): Promise<Entry[] | null> {
    const entries: Entry[] = [];
    for (const item of list) {
      const start = await startOf(item);
      if (start === null) return null;
      const title = typeof item.title === "string" ? item.title.trim() : "";
      entries.push({ title: shorten(title, MAX_TITLE_CHARS), start, items: itemsOf(item), depth, sharesNextStart: true });
    }
    return entries;
  }

  const refuse = (reason: OutlineRefusal): OutlineList => ({ ok: false, reason, dropped, entries: items.length });

  if (items.length === 0) return refuse("no_outline");
  if (items.length > MAX_RAW_ENTRIES) return refuse("outline_too_long");
  let list: Entry[];
  try {
    const top = await resolve(items, 0);
    if (top === null) return refuse("outline_entry_without_page");
    const ordered = withoutStrays(top);
    dropped += ordered.dropped;
    if (ordered.kept === null) return refuse("outline_out_of_order");
    list = mergeSamePage(ordered.kept);
  } catch (err) {
    if (err instanceof TimeIsUp) return refuse("timeout");
    throw err;
  }
  if (list.length < MIN_OUTLINE_ENTRIES) return refuse("outline_too_shallow");
  if ((list[list.length - 1].start + 1) / numPages < OUTLINE_LAST_START_MIN) return refuse("outline_stops_early");
  // Contents that begin late, such as those of the annexes only. The opening pages in the prompt need not reach that far.
  if (list[0].start > 0) {
    list.unshift({ title: BEFORE_FIRST_ENTRY, start: 0, items: [], depth: 0, sharesNextStart: true });
  }
  if (list.length > MAX_OUTLINE_ENTRIES) return refuse("outline_too_long");

  const endOf = (i: number) => list[i + 1]?.start ?? numPages;
  /** Without the page that it shares with the next one. */
  const ownPages = (i: number) => endOf(i) - list[i].start;

  /** The sub-entries of `parent`, which goes on to `end`. Null when they are no help: then it is divided by pages. */
  async function subEntries(parent: Entry, end: number, room: number): Promise<Entry[] | null> {
    if (parent.items.length === 0 || parent.items.length > room) return null;
    let subs: Entry[] | null;
    try {
      subs = await resolve(parent.items, parent.depth + 1);
    } catch (err) {
      if (err instanceof TimeIsUp) return null;
      throw err;
    }
    const inside = subs?.filter((sub) => sub.start >= parent.start && sub.start < end) ?? [];
    const ordered = withoutStrays(inside);
    if (ordered.kept === null || ordered.kept.length === 0) return null;
    const entries = mergeSamePage(ordered.kept).map((sub) => ({ ...sub, title: under(parent.title, sub.title) }));
    // The pages before the first sub-entry.
    if (entries[0].start > parent.start) entries.unshift({ ...parent, items: [] });
    if (entries.length > room) return null;
    dropped += (subs?.length ?? 0) - ordered.kept.length;
    entries[entries.length - 1].sharesNextStart = parent.sharesNextStart;
    return entries;
  }
  function byPages(entry: Entry, pages: number, room: number): Entry[] {
    const of = Math.min(Math.ceil(pages / MAX_PART_PAGES), room);
    return Array.from({ length: of }, (_, i) => {
      const suffix = of === 1 ? "" : ` (part ${i + 1} of ${of})`;
      return {
        ...entry,
        title: `${shorten(entry.title, MAX_TITLE_CHARS - suffix.length)}${suffix}`,
        start: entry.start + Math.floor((i * pages) / of),
        items: [],
        ...(of === 1 ? {} : { part: { n: i + 1, of } }),
        sharesNextStart: i === of - 1 && entry.sharesNextStart,
      };
    });
  }

  // Longest first, so that the places left go to the entries that need them most.
  let full = false;
  const divided = new Set<Entry>();
  for (;;) {
    let longest = -1;
    for (let i = 0; i < list.length; i++) {
      if (divided.has(list[i]) || ownPages(i) <= MAX_PART_PAGES) continue;
      if (longest === -1 || ownPages(i) > ownPages(longest)) longest = i;
    }
    if (longest === -1) break;
    const entry = list[longest];
    const pages = ownPages(longest);
    const room = MAX_OUTLINE_ENTRIES - list.length + 1;
    let parts = await subEntries(entry, endOf(longest), room);
    if (parts === null) {
      parts = byPages(entry, pages, room);
      full ||= pages / parts.length > MAX_PART_PAGES;
      for (const part of parts) divided.add(part);
    }
    list.splice(longest, 1, ...parts);
  }

  const outline = list.map((entry, i): ChapterIndex => ({
    title: entry.title,
    startPage: entry.start + 1,
    endPage: Math.min(numPages, endOf(i) + (entry.sharesNextStart ? 1 : 0)),
    depth: entry.depth,
    ...(entry.part ? { part: entry.part } : {}),
  }));
  return { ok: true, outline, dropped, full };
}
