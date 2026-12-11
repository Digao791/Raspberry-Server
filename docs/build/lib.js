const fs = require('fs');
const d = require('docx');
const {
  Paragraph, TextRun, HeadingLevel, Table, TableRow, TableCell, WidthType, ShadingType,
  AlignmentType, ImageRun, BorderStyle, PageBreak, LevelFormat,
} = d;

const NAVY = '1F3A5F', TEAL = '2A9D8F', GREY = '5A6672';
const CONTENT_W = 9026; // A4 with 1in margins, in DXA
const CONTENT_PX = 600;

// inline markup: **bold**, `code`
function runs(text, base = {}) {
  const out = [];
  const re = /(\*\*[^*]+\*\*|`[^`]+`)/g;
  let last = 0, m;
  while ((m = re.exec(text))) {
    if (m.index > last) out.push(new TextRun({ text: text.slice(last, m.index), ...base }));
    const t = m[0];
    if (t.startsWith('**')) out.push(new TextRun({ text: t.slice(2, -2), bold: true, ...base }));
    else out.push(new TextRun({ text: t.slice(1, -1), font: 'Consolas', size: 19, color: '7A2E0E', ...base }));
    last = m.index + t.length;
  }
  if (last < text.length) out.push(new TextRun({ text: text.slice(last), ...base }));
  return out;
}

let h1count = 0;
const H1 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_1, pageBreakBefore: h1count++ > 0, children: [new TextRun(t)] });
const H2 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_2, children: [new TextRun(t)] });
const H3 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_3, children: [new TextRun(t)] });
const P = (t, opts = {}) => new Paragraph({ children: runs(t), spacing: { after: 120, line: 276 }, alignment: opts.align, ...opts.p });
const bullets = (items, ref = 'bullets') => items.map((t) => new Paragraph({ numbering: { reference: ref, level: 0 }, children: runs(t), spacing: { after: 60, line: 264 } }));
const steps = (items, instance) => items.map((t) => new Paragraph({ numbering: { reference: 'steps', level: 0, instance }, children: runs(t), spacing: { after: 60, line: 264 } }));

function code(lines, label) {
  const arr = Array.isArray(lines) ? lines : lines.split('\n');
  const border = { style: BorderStyle.SINGLE, size: 4, color: 'C9D3DD', space: 4 };
  const out = [];
  if (label) out.push(new Paragraph({ children: [new TextRun({ text: label, size: 17, color: GREY, italics: true })], spacing: { before: 80, after: 20 }, keepNext: true }));
  arr.forEach((l, i) => out.push(new Paragraph({
    children: [new TextRun({ text: l === '' ? ' ' : l, font: 'Consolas', size: 17, color: '1B2733' })],
    shading: { type: ShadingType.CLEAR, color: 'auto', fill: 'F3F6F9' },
    border: { top: i === 0 ? border : undefined, left: border, bottom: i === arr.length - 1 ? border : undefined, right: border },
    spacing: { before: 0, after: i === arr.length - 1 ? 140 : 0, line: 240 },
    keepNext: arr.length <= 14 ? i < arr.length - 1 : i < 2, keepLines: true,
  })));
  return out;
}

function note(text, kind = 'info') {
  const colors = { info: ['E8F1FA', NAVY], warn: ['FFF4E5', 'B85C00'], ok: ['E6F4F1', '1F7A6E'] }[kind];
  const label = { info: 'Note: ', warn: 'Attention: ', ok: 'Result: ' }[kind];
  return new Paragraph({
    children: [new TextRun({ text: label, bold: true, color: colors[1] }), ...runs(text)],
    shading: { type: ShadingType.CLEAR, color: 'auto', fill: colors[0] },
    border: { left: { style: BorderStyle.SINGLE, size: 24, color: colors[1], space: 8 } },
    spacing: { before: 80, after: 160, line: 264 }, indent: { left: 120, right: 120 },
  });
}

function table(headers, rows, widths) {
  const total = widths.reduce((a, b) => a + b, 0);
  const scaled = widths.map((w) => Math.round((w / total) * CONTENT_W));
  scaled[scaled.length - 1] += CONTENT_W - scaled.reduce((a, b) => a + b, 0);
  const cellBorder = { style: BorderStyle.SINGLE, size: 4, color: 'C9D3DD' };
  const borders = { top: cellBorder, bottom: cellBorder, left: cellBorder, right: cellBorder };
  const mk = (txt, i, head, zebra) => new TableCell({
    width: { size: scaled[i], type: WidthType.DXA }, borders,
    shading: { type: ShadingType.CLEAR, color: 'auto', fill: head ? NAVY : zebra ? 'F6F8FA' : 'FFFFFF' },
    margins: { top: 50, bottom: 50, left: 90, right: 90 },
    children: String(txt).split('\n').map((line) => new Paragraph({ children: runs(line, head ? { bold: true, color: 'FFFFFF', size: 19 } : { size: 19 }), spacing: { after: 0, line: 252 } })),
  });
  return new Table({
    width: { size: CONTENT_W, type: WidthType.DXA }, columnWidths: scaled,
    rows: [
      new TableRow({ tableHeader: true, cantSplit: true, children: headers.map((h, i) => mk(h, i, true)) }),
      ...rows.map((r, ri) => new TableRow({ cantSplit: true, children: r.map((c, i) => mk(c, i, false, ri % 2 === 1)) })),
    ],
  });
}
const spacer = () => new Paragraph({ children: [], spacing: { after: 80 } });

function pngSize(file) {
  const b = fs.readFileSync(file);
  return [b.readUInt32BE(16), b.readUInt32BE(20)];
}
function img(file, caption, maxW = CONTENT_PX, maxH = 760) {
  const [w, h] = pngSize(file);
  let W = Math.min(maxW, w / 2), H = (h * W) / w;
  if (H > maxH) { H = maxH; W = (w * H) / h; }
  return [
    new Paragraph({ alignment: AlignmentType.CENTER, keepNext: true, spacing: { before: 120, after: 40 }, children: [new ImageRun({ type: 'png', data: fs.readFileSync(file), transformation: { width: Math.round(W), height: Math.round(H) } })] }),
    new Paragraph({ alignment: AlignmentType.CENTER, spacing: { after: 200 }, children: [new TextRun({ text: caption, italics: true, size: 18, color: GREY })] }),
  ];
}

module.exports = { d, H1, H2, H3, P, bullets, steps, code, note, table, img, spacer, runs, NAVY, TEAL, GREY, CONTENT_W };
