// Builds a PDF in memory with many pages, text on each page and a nested table of contents (#14980).
//
// Per `cq-test-fixtures-synthesized-only`: no real PDF files in the repo. Plain PDF text, like `tiny-pdf.ts`, so real pdfjs reads
// it. `padToBytes` adds one object that nothing uses, before a valid xref: the file gets large and stays quick to read.

export interface OutlineSpec {
  title: string;
  /** 1-based. Without it the entry has no destination; with a page that does not exist it is broken. */
  page?: number;
  /** How the entry names its page: in itself (default), as an action, or with a name that the catalog explains. */
  form?: "dest" | "action" | "name";
  items?: OutlineSpec[];
}

export interface OutlinePdfSpec {
  pages: number;
  /** The text of a page (1-based). Default: "Text of page N." */
  text?: (page: number) => string;
  outline?: OutlineSpec[];
  padToBytes?: number;
  /** The root of the page tree is also a child of its own child. */
  circularTree?: boolean;
  /** This page stands in the page tree again as page `at`; the pages from there on move by one. */
  repeatedPage?: { page: number; at: number };
}

const escaped = (text: string) => text.replace(/[\\()]/g, "\\$&");
/** pdfjs leaves out what lies beyond the edge of the page, so long text is broken into lines. */
const lines = (text: string) => text.match(/.{1,80}(?:\s|$)|.{1,80}/g) ?? [""];

export function buildOutlinePdf({ pages, text = (n) => `Text of page ${n}.`, outline = [], padToBytes = 0, circularTree = false, repeatedPage }: OutlinePdfSpec): Buffer {
  const objects: string[] = [];
  /** Object numbers are 1-based positions in `objects`. */
  const add = (body: string) => objects.push(body);
  const FIRST_PAGE = 4;
  const pageId = (page: number) => FIRST_PAGE + (page - 1) * 2;

  add(""); // 1: catalog, filled in below
  const kids = Array.from({ length: pages }, (_, i) => `${pageId(i + 1)} 0 R`);
  if (repeatedPage) kids.splice(repeatedPage.at - 1, 0, kids[repeatedPage.page - 1]);
  add(`<</Type /Pages /Kids [${kids.join(" ")}] /Count ${kids.length}>>`);
  add("<</Type /Font /Subtype /Type1 /BaseFont /Helvetica>>");
  for (let page = 1; page <= pages; page++) {
    const shown = lines(text(page)).map((line) => `(${escaped(line.trimEnd())}) Tj T*`);
    const stream = `BT\n/F1 12 Tf\n14 TL\n50 750 Td\n${shown.join("\n")}\nET\n`;
    add(`<</Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents ${pageId(page) + 1} 0 R /Resources <</Font <</F1 3 0 R>>>>>>`);
    add(`<</Length ${stream.length}>>\nstream\n${stream}endstream`);
  }

  if (circularTree) {
    const child = add("<</Type /Pages /Parent 2 0 R /Kids [2 0 R] /Count 1>>");
    objects[1] = objects[1].replace("] /Count", ` ${child} 0 R] /Parent ${child} 0 R /Count`);
  }

  const names: string[] = [];
  const target = ({ page, form = "dest" }: OutlineSpec): string => {
    if (page === undefined) return "";
    const place = `[${page <= pages ? pageId(page) : 99_999} 0 R /Fit]`;
    if (form === "action") return ` /A <</S /GoTo /D ${place}>>`;
    if (form === "dest") return ` /Dest ${place}`;
    names.push(`/place${names.length} ${place}`);
    return ` /Dest /place${names.length - 1}`;
  };

  /** Adds the entries of one level and gives the numbers of the first and the last. */
  const addLevel = (entries: OutlineSpec[], parent: number): { first: number; last: number } => {
    const ids = entries.map(() => add(""));
    entries.forEach((entry, i) => {
      const children = entry.items?.length ? addLevel(entry.items, ids[i]) : null;
      objects[ids[i] - 1] = [
        `<</Title (${escaped(entry.title)}) /Parent ${parent} 0 R`,
        target(entry),
        i > 0 ? ` /Prev ${ids[i - 1]} 0 R` : "",
        i < ids.length - 1 ? ` /Next ${ids[i + 1]} 0 R` : "",
        children ? ` /First ${children.first} 0 R /Last ${children.last} 0 R /Count ${entry.items?.length}` : "",
        ">>",
      ].join("");
    });
    return { first: ids[0], last: ids[ids.length - 1] };
  };
  let catalog = "<</Type /Catalog /Pages 2 0 R";
  if (outline.length > 0) {
    const root = add("");
    const { first, last } = addLevel(outline, root);
    objects[root - 1] = `<</Type /Outlines /First ${first} 0 R /Last ${last} 0 R /Count ${outline.length}>>`;
    catalog += ` /Outlines ${root} 0 R${names.length > 0 ? ` /Dests <<${names.join(" ")}>>` : ""}`;
  }
  objects[0] = `${catalog}>>`;

  const chunks: Buffer[] = [Buffer.from("%PDF-1.4\n%\xE2\xE3\xCF\xD3\n", "latin1")];
  let size = chunks[0].length;
  const append = (chunk: Buffer) => {
    chunks.push(chunk);
    size += chunk.length;
  };
  const offsets: number[] = [];
  objects.forEach((body, i) => {
    offsets.push(size);
    append(Buffer.from(`${i + 1} 0 obj\n${body}\nendobj\n`, "latin1"));
  });
  // The xref and the trailer come after it, so the file ends up a little above `padToBytes`.
  const padding = padToBytes - size;
  if (padding > 0) {
    offsets.push(size);
    append(Buffer.from(`${offsets.length} 0 obj\n<</Length ${padding}>>\nstream\n`, "latin1"));
    append(Buffer.alloc(padding, 0x20));
    append(Buffer.from("\nendstream\nendobj\n", "latin1"));
  }
  const xref = size;
  append(
    Buffer.from(
      `xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n${offsets.map((o) => `${String(o).padStart(10, "0")} 00000 n \n`).join("")}` +
        `trailer\n<</Size ${offsets.length + 1} /Root 1 0 R>>\nstartxref\n${xref}\n%%EOF\n`,
      "latin1",
    ),
  );
  return Buffer.concat(chunks);
}
