// Shared helpers for scripts/make_report.js: CSV reading, number formats, docx building blocks.
const fs = require("fs");
const path = require("path");
const {
  Paragraph, TextRun, Table, TableRow, TableCell, ImageRun, AlignmentType, WidthType, BorderStyle,
  ShadingType, HeadingLevel,
} = require("docx");

const PROJ = path.resolve(__dirname, "..");
const OUT = path.join(PROJ, "outputs");

function parseCsv(text) {
  const rows = [];
  let row = [], field = "", q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) {
      if (c === '"' && text[i + 1] === '"') { field += '"'; i++; }
      else if (c === '"') q = false;
      else field += c;
    } else if (c === '"') q = true;
    else if (c === ",") { row.push(field); field = ""; }
    else if (c === "\n") { row.push(field); rows.push(row); row = []; field = ""; }
    else if (c !== "\r") field += c;
  }
  if (field.length || row.length) { row.push(field); rows.push(row); }
  const [h, ...body] = rows.filter((r) => r.length > 1 || r[0] !== "");
  return body.map((r) => Object.fromEntries(h.map((k, i) => [k, r[i]])));
}
const csv = (rel) => parseCsv(fs.readFileSync(path.join(OUT, rel), "utf8"));
const dataCsv = (f) => parseCsv(fs.readFileSync(path.join(PROJ, "data", f), "utf8"));
const num = (v) => (v === "Inf" ? Infinity : v === "NaN" || v === "" || v === undefined ? NaN : Number(v));
const bn = (v, d = 2) => `$${(num(v) / 1e9).toFixed(d)}bn`;
const mUSD = (v) => `$${Math.round(num(v) / 1e6).toLocaleString("en-US")}m`;
const fmt = (v, d = 0) => num(v).toLocaleString("en-US", { minimumFractionDigits: d, maximumFractionDigits: d });

const FONT = "Arial";
const SZ = 22; // 11 pt body
const border = { style: BorderStyle.SINGLE, size: 4, color: "BBBBBB" };
const borders = { top: border, bottom: border, left: border, right: border };

// **bold**, _{sub}, ^{sup}
function runs(text, size = SZ, extra = {}) {
  const parts = String(text).split(/(\*\*[^*]+\*\*|_\{[^}]+\}|\^\{[^}]+\})/).filter(Boolean);
  return parts.map((s) => {
    if (s.startsWith("**")) return new TextRun({ font: FONT, text: s.slice(2, -2), bold: true, size, ...extra });
    if (s.startsWith("_{")) return new TextRun({ font: FONT, text: s.slice(2, -1), subScript: true, size, ...extra });
    if (s.startsWith("^{")) return new TextRun({ font: FONT, text: s.slice(2, -1), superScript: true, size, ...extra });
    return new TextRun({ font: FONT, text: s, size, ...extra });
  });
}
const P = (text, opts = {}) => new Paragraph({ spacing: { after: 100, line: 252 }, alignment: AlignmentType.JUSTIFIED, ...opts, children: runs(text) });
const EQ = (text, label = "") => new Paragraph({
  spacing: { before: 30, after: 30 }, indent: { left: 360 },
  tabStops: [{ type: "right", position: 9360 }],
  children: [...runs(text, 20, { font: "Cambria Math" }), ...(label ? [new TextRun({ font: FONT, text: "\t" + label, size: 18 })] : [])],
});
const EQX = (eq, expl, label) => new Paragraph({
  spacing: { before: 20, after: 40 }, indent: { left: 360 },
  tabStops: [{ type: "right", position: 9360 }],
  children: [...runs(eq, 20, { font: "Cambria Math" }), new TextRun({ font: FONT, text: "  — ", size: 19, color: "555555" }),
    ...runs(expl, 19, { color: "555555" }), new TextRun({ font: FONT, text: "\t" + label, size: 18 })],
});
const H1 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_1, children: [new TextRun(t)] });
const H2 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_2, children: [new TextRun(t)] });
const Cap = (t) => new Paragraph({ spacing: { before: 40, after: 140 }, alignment: AlignmentType.JUSTIFIED, children: runs(t, 18, { color: "444444" }) });
const Fig = (rel, w, h) => new Paragraph({
  alignment: AlignmentType.CENTER, spacing: { before: 60, after: 0 }, keepNext: true,
  children: [new ImageRun({ type: "png", data: fs.readFileSync(path.join(OUT, rel)), transformation: { width: w, height: h } })],
});

function table(header, rows, widths, { leftCols = 1, size = 16, center = [] } = {}) {
  const total = widths.reduce((a, b) => a + b, 0);
  const cell = (txt, i, isHead) => new TableCell({
    borders, width: { size: widths[i], type: WidthType.DXA },
    shading: isHead ? { fill: "E8EEF6", type: ShadingType.CLEAR } : undefined,
    margins: { top: 30, bottom: 30, left: 60, right: 60 },
    children: [new Paragraph({
      spacing: { before: 0, after: 0, line: 228 },
      alignment: center.includes(i) ? AlignmentType.CENTER : i < leftCols ? AlignmentType.LEFT : AlignmentType.RIGHT,
      children: runs(String(txt), size, isHead ? { bold: true } : {}),
    })],
  });
  return new Table({
    width: { size: total, type: WidthType.DXA }, columnWidths: widths,
    rows: [
      new TableRow({ tableHeader: true, children: header.map((h, i) => cell(h, i, true)) }),
      ...rows.map((r) => new TableRow({ cantSplit: true, children: r.map((v, i) => cell(v, i, false)) })),
    ],
  });
}

module.exports = { PROJ, OUT, csv, dataCsv, num, bn, mUSD, fmt, runs, P, EQ, EQX, H1, H2, Cap, Fig, table, FONT, SZ };
