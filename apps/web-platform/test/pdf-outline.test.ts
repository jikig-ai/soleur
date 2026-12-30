// #14980 (S12): how the table of contents of a PDF becomes the list of parts.

import { describe, expect, it, vi } from "vitest";

import { buildOutline, MAX_OUTLINE_ENTRIES, type OutlineItem } from "@/server/pdf-outline";

/** An entry on a 1-based page. `null`: it has no page. */
const at = (page: number | null, title = `p${page}`, items: OutlineItem[] = []): OutlineItem => ({
  title,
  dest: page === null ? null : page,
  items,
});
const pageOf = async (dest: unknown) => (dest as number) - 1;
const never = async () => false;
const build = (items: OutlineItem[], numPages = 500, over: Partial<Parameters<typeof buildOutline>[1]> = {}) =>
  buildOutline(items, { numPages, pageOf, timeIsUp: never, ...over });

/** The first page of each top entry, without the pages before the first one. */
async function starts(pages: number[], numPages = 500): Promise<{ pages: number[]; dropped: number } | string> {
  const result = await build(pages.map((p) => at(p)), numPages);
  if (!result.ok) return result.reason;
  const titles = result.outline.flatMap((c) => /^p(\d+)/.exec(c.title)?.slice(1).map(Number) ?? []);
  return { pages: [...new Set(titles)], dropped: result.dropped };
}
const lines = async (items: OutlineItem[], numPages: number) => {
  const result = await build(items, numPages);
  if (!result.ok) throw new Error(result.reason);
  return result.outline.map((c) => `${c.title} ${c.startPage}-${c.endPage}`);
};

const REAL = [10, 50, 100, 150, 200, 250, 300, 380, 450, 470];

describe("entries out of order (T22)", () => {
  it.each([
    ["none", REAL, { pages: REAL, dropped: 0 }],
    ["a stray entry first", [400, ...REAL], { pages: REAL, dropped: 1 }],
    ["one in the middle", [10, 50, 400, 100, 150, 200, 250, 300, 380, 450, 470], { pages: REAL, dropped: 1 }],
    ["one at the end", [...REAL, 5], { pages: REAL, dropped: 1 }],
    ["two first: the real chapters would be lost", [400, 410, ...REAL], "outline_out_of_order"],
    ["two in the middle", [10, 50, 400, 410, 100, 150, 200, 250, 300, 380, 450, 470], "outline_out_of_order"],
    ["two short ones in the middle", [10, 50, 100, 150, 20, 30, 200, 250, 300, 380, 450, 470], { pages: REAL, dropped: 2 }],
    ["broken ones on page 1", [10, 50, 1, 100, 1, 1, 150, 200, 300, 450], { pages: [10, 50, 100, 150, 200, 300, 450], dropped: 3 }],
    ["a list of figures", [...REAL, 12, 60, 120, 210, 320, 455, 480], { pages: [...REAL, 480], dropped: 6 }],
    ["a list inside one chapter: refused", [...REAL, 205, 210, 220], "outline_out_of_order"],
    ["the earlier of two is the stray one", [7, 11, 9, 179, 375], { pages: [7, 9, 179, 375], dropped: 1 }],
  ] as const)("%s", async (_name, pages, expected) => {
    expect(await starts([...pages])).toEqual(expected);
  });
});

describe("usable or not", () => {
  it.each([
    ["the last entry at 0.798", [1, 200, 399], 500, "ok"],
    ["the last entry at 0.4", [1, 100, 200], 500, "outline_stops_early"],
    ["two entries", [1, 400], 500, "outline_too_shallow"],
    ["two places for three entries", [1, 1, 400], 500, "outline_too_shallow"],
    ["151 entries", Array.from({ length: 151 }, (_, i) => i + 1), 151, "outline_too_long"],
    ["150 entries", Array.from({ length: 150 }, (_, i) => i + 1), 150, "ok"],
  ] as const)("%s", async (_name, pages, numPages, expected) => {
    const result = await build(pages.map((p) => at(p)), numPages);
    expect(result.ok ? "ok" : result.reason).toBe(expected);
  });

  it("no entries", async () => {
    expect(await build([])).toMatchObject({ ok: false, reason: "no_outline" });
  });

  it("an entry without a page takes the page of its first sub-entry that has one", async () => {
    expect(await lines([at(1, "A"), at(null, "B", [at(null), at(11, "B1")]), at(21, "C")], 30)).toEqual(["A 1-11", "B 11-21", "C 21-30"]);
    expect(await build([at(1), at(null, "B", [at(null)]), at(21)], 30)).toMatchObject({
      ok: false,
      reason: "outline_entry_without_page",
      entries: 3,
    });
  });

  it("entries on the same page become one, with both titles", async () => {
    expect(await lines([at(1, "Part I"), at(1, "Chapter 1"), at(11, "Chapter 2"), at(21, "Chapter 3")], 30)).toEqual([
      "Part I / Chapter 1 1-11",
      "Chapter 2 11-21",
      "Chapter 3 21-30",
    ]);
  });
});

describe("the pages before the first entry", () => {
  it("are an entry too, divided like the others", async () => {
    expect(await lines([at(61, "Annex A"), at(71, "Annex B"), at(81, "Annex C")], 90)).toEqual([
      "Pages before the first entry (part 1 of 2) 1-30",
      "Pages before the first entry (part 2 of 2) 31-61",
      "Annex A 61-71",
      "Annex B 71-81",
      "Annex C 81-90",
    ]);
  });

  it("do not count for the limit of 150: a cover page must not cost all the chapters", async () => {
    const pages = (n: number) => Array.from({ length: n }, (_, i) => at(i + 2));
    const full = await build(pages(150), 200);
    expect(full.ok && full.outline.length).toBe(151);
    expect(await build(pages(151), 200)).toMatchObject({ ok: false, reason: "outline_too_long" });
    // There is no room left to divide them. They stay whole.
    const late = await build(pages(150).map((_, i) => at(i + 62)), 300);
    expect(late.ok && [late.outline.length, late.outline[0], late.full]).toEqual([
      151,
      { title: "Pages before the first entry", startPage: 1, endPage: 62, depth: 0 },
      true,
    ]);
  });

  it("do not make up for contents with too few entries", async () => {
    expect(await build([at(100), at(400)])).toMatchObject({ ok: false, reason: "outline_too_shallow" });
  });
});

it("a file with more than 2,000 entries is refused before any is looked up", async () => {
  const spy = vi.fn(pageOf);
  const many = (n: number) => Array.from({ length: n }, (_, i) => at(1 + Math.floor((i * 100) / n), `t${i}`, [at(1), at(1)]));
  expect(await build(many(2_001), 100, { pageOf: spy })).toMatchObject({ ok: false, reason: "outline_too_long", entries: 2_001 });
  expect(spy).not.toHaveBeenCalled();
  expect(await build(many(2_000), 100, { pageOf: spy })).toMatchObject({ ok: true });
});

describe("long entries", () => {
  const book = (items: OutlineItem[]) => [at(1, "A"), at(11, "Long", items), at(111, "Z")];

  it("sub-entries take the place of their parent, with the pages before the first and the page they share", async () => {
    expect(await lines(book([at(21, "One"), at(51, "Two"), at(91, "Three")]), 120)).toEqual([
      "A 1-11",
      "Long 11-21",
      "Long > One 21-51",
      // 40 pages of its own; the one it shares does not count.
      "Long > Two 51-91",
      "Long > Three 91-111",
      "Z 111-120",
    ]);
  });

  it("goes on to the second level", async () => {
    const items = [at(11, "One", [at(11, "a"), at(41, "b")]), at(71, "Two")];
    expect(await lines(book(items), 120)).toEqual([
      "A 1-11",
      "Long > One > a 11-41",
      "Long > One > b 41-71",
      "Long > Two 71-111",
      "Z 111-120",
    ]);
  });

  it("without sub-entries it is divided into equal parts, and no page is left out", async () => {
    const result = await build(book([]), 120);
    if (!result.ok) throw new Error(result.reason);
    expect(result.outline.slice(1, 4)).toEqual([
      { title: "Long (part 1 of 3)", startPage: 11, endPage: 43, depth: 0, part: { n: 1, of: 3 } },
      { title: "Long (part 2 of 3)", startPage: 44, endPage: 76, depth: 0, part: { n: 2, of: 3 } },
      { title: "Long (part 3 of 3)", startPage: 77, endPage: 111, depth: 0, part: { n: 3, of: 3 } },
    ]);
  });

  it("strays that hide the real sub-entries: this entry is divided by pages, the rest stays", async () => {
    const items = [at(90, "x"), at(95, "y"), at(20, "One"), at(30, "Two"), at(40, "Three"), at(100, "Four")];
    expect(await lines(book(items), 120)).toEqual(["A 1-11", "Long (part 1 of 3) 11-43", "Long (part 2 of 3) 44-76", "Long (part 3 of 3) 77-111", "Z 111-120"]);
  });

  it("tabs, line breaks and control characters in a title become one space", async () => {
    const title = "\t6.8\tDecision\u0007 \r\nAnalysis\u0085";
    expect((await lines([at(1, title), at(41, "B"), at(81, "C")], 90))[0]).toBe("6.8 Decision Analysis 1-41");
  });

  it("titles have at most 256 characters, and the parent's gives way", async () => {
    const long = "L".repeat(300);
    const [, front, sub] = await lines([at(1, "A"), at(11, long, [at(41, "S".repeat(200))]), at(81, "Z")], 90);
    expect(front).toBe(`${"L".repeat(256)} 11-41`);
    expect(sub).toBe(`${"L".repeat(53)} > ${"S".repeat(200)} 41-81`);
    const parts = await lines([at(1, "A"), at(11, long), at(81, "Z")], 90);
    expect(parts[1]).toBe(`${"L".repeat(256 - 14)} (part 1 of 2) 11-45`);
  });

  it("when places are short, the longest goes first and gets what is left", async () => {
    // 400 pages, 100 pages, then short ones.
    const items = (short: number) => [at(1, "Rest"), at(401, "Hundred"), ...Array.from({ length: short }, (_, i) => at(501 + i))];
    const none = await build(items(148), 648);
    if (!none.ok) throw new Error(none.reason);
    expect(none.outline).toHaveLength(MAX_OUTLINE_ENTRIES);
    expect(none.full).toBe(true);
    const two = await build(items(146), 646);
    if (!two.ok) throw new Error(two.reason);
    expect(two.outline).toHaveLength(MAX_OUTLINE_ENTRIES);
    expect(two.full).toBe(true);
    expect(two.outline.slice(0, 4).map((c) => `${c.title} ${c.startPage}-${c.endPage}`)).toEqual([
      "Rest (part 1 of 3) 1-133",
      "Rest (part 2 of 3) 134-266",
      "Rest (part 3 of 3) 267-401",
      "Hundred 401-501",
    ]);
  });

  it("sub-entries that cannot fit are not looked up", async () => {
    const spy = vi.fn(pageOf);
    const items = Array.from({ length: 160 }, (_, i) => at(11 + (i % 90)));
    expect(await build(book(items), 120, { pageOf: spy })).toMatchObject({ ok: true });
    expect(spy).toHaveBeenCalledTimes(3);
  });
});

describe("the time limit", () => {
  /** The time is up after `n` lookups. */
  const upAfter = (n: number) => {
    let asked = 0;
    return async () => ++asked > n;
  };
  const items = [at(1, "A"), at(11, "Long", [at(11, "One"), at(61, "Two")]), at(111, "Z")];

  it("at the top level the contents are refused", async () => {
    expect(await build(items, 120, { timeIsUp: upAfter(2) })).toMatchObject({ ok: false, reason: "timeout" });
  });

  it("below it the entry is divided by pages", async () => {
    const result = await build(items, 120, { timeIsUp: upAfter(4) });
    expect(result.ok && result.outline.map((c) => c.title)).toEqual(["A", "Long (part 1 of 3)", "Long (part 2 of 3)", "Long (part 3 of 3)", "Z"]);
  });
});
