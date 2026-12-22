// Builds the agreement PDF that rides along with an invoice email when the invoice builder's
// "Signed agreement: Attach the PDF to the email" is chosen (invoices.agreement_mode = 'attach').
//
// What the client sees is the agreement page in their portal (app/src/client/ClientAgreement.tsx, which renders
// Document() from app/src/staff/AgreementEditor.tsx and paginates it with app/src/staff/printPages.ts).
// This file draws the same document from the same saved data, in the same order and wording:
//   - clause text comes from agreementTemplate.ts, copied unchanged from app/src/lib by scripts/sync-shared.sh;
//   - build(), toParas() and the helpers below are line-for-line ports of AgreementEditor.tsx, client view only
//     (draft = false, marks as the agreement was published with). Change them together.
//   - pages follow printPages.ts: Letter, 0.5 in margins, blocks never split, a heading stays with the next block,
//     a section heading in the bottom quarter starts a new page, manual page breaks, "ABAYA DESIGN STUDIO | n" footer,
//     and table-of-contents page numbers from this layout.
// Fonts are the standard Helvetica set (the page uses Arial for text and Lato Bold for headings), so a line can
// wrap a word earlier or later than in the browser and a page break can fall a block apart. The words, fees,
// signatures and initials are the same.
// A paper-signed agreement is not drawn: its signed scan (agreements.signed_copy) is what the client has, so that file is sent.
import { PDFDocument, StandardFonts, rgb, type PDFFont, type PDFImage, type PDFPage, type RGB } from 'npm:pdf-lib@1.17.1'
import type { SupabaseClient } from 'npm:@supabase/supabase-js@2'
import { STANDARD, OPEN_CLAUSES, phaseRows, numberedPhases, FIRM_NAME_BEFORE_2026_12, type DocState, type Clause } from './agreementTemplate.ts'

// ---------------------------------------------------------------- ported from AgreementEditor.tsx (keep in step)
const W = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve']
const TEENS = ['ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen']
const TENS = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety']
const spell = (k: number): string => {
  if (k < 10) return W[k]
  if (k < 20) return TEENS[k - 10]
  if (k < 100) return TENS[Math.floor(k / 10)] + (k % 10 ? '-' + W[k % 10] : '')
  if (k < 1000) return W[Math.floor(k / 100)] + ' hundred' + (k % 100 ? ' ' + spell(k % 100) : '')
  if (k < 10000) return W[Math.floor(k / 1000)] + ' thousand' + (k % 1000 ? ' ' + spell(k % 1000) : '')
  return String(k)
}
const words = (n: number | string, v2 = false) => {
  if (!v2) { const k = Math.round(+n || 0); return (W[k] || String(k)) + ' (' + k + ')' }
  const t = String(n ?? '').trim()
  if (t && !/^\d+(\.\d+)?$/.test(t)) return t
  const k = Math.round(+t || 0); return spell(k) + ' (' + k + ')'
}
const money = (n: number | string) => '$ ' + (+n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday']
const MON = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']
const longDateOf = (v: string) => { const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v || ''); if (!m) return ''; const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])); return `${DAYS[d.getUTCDay()]}, ${MON[d.getUTCMonth()]} ${d.getUTCDate()}, ${d.getUTCFullYear()}` }
const lines = (t: string) => (t || '').split('\n').map((x) => x.trim()).filter(Boolean)
const parasOf = (t: string) => { const a = (t || '').replace(/\r/g, '').split('\n').map((x) => x.trim()); while (a.length && !a[0]) a.shift(); while (a.length && !a[a.length - 1]) a.pop(); return a.map((x) => x || '\u00a0') }
type Run = { t: string; k: 'same' | 'add' | 'del' }
const tok = (t: string, br2 = false) => (br2 ? t.replace(/\r/g, '').split(/(\n|[^\S\n]+)/) : t.split(/(\n|\s+)/)).filter((x) => x !== '')
function diff(a: string, b: string, br2 = false): Run[] {
  const A = tok(a, br2), B = tok(b, br2), n = A.length, m = B.length
  const L: number[][] = Array.from({ length: n + 1 }, () => new Array(m + 1).fill(0))
  for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) L[i][j] = A[i] === B[j] ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1])
  const out: Run[] = []
  const push = (t: string, k: Run['k']) => { const last = out[out.length - 1]; if (last && last.k === k && t !== '\n' && last.t !== '\n') last.t += t; else out.push({ t, k }) }
  let i = 0, j = 0
  while (i < n && j < m) { if (A[i] === B[j]) { push(A[i], 'same'); i++; j++ } else if (L[i + 1][j] >= L[i][j + 1]) push(A[i++], 'del'); else push(B[j++], 'add') }
  while (i < n) push(A[i++], 'del'); while (j < m) push(B[j++], 'add')
  return out
}
const markupText = (m?: string) => {
  const pct = Math.round(((Number(m) >= 1 ? Number(m) : 1.15) - 1) * 1000) / 10
  const P: Record<number, string> = { 5: 'five', 10: 'ten', 12: 'twelve', 15: 'fifteen', 18: 'eighteen', 20: 'twenty', 25: 'twenty-five', 30: 'thirty', 35: 'thirty-five', 40: 'forty', 50: 'fifty' }
  return P[pct] ? `${P[pct]} percent (${pct}%)` : `${pct}%`
}
const hasConsultants = (x?: string) => !!x && !/^\s*(n\/?a|none)\.?\s*$/i.test(x)
const abbrCols = (doc: DocState): 1 | 2 => doc.abbrCols ?? ((doc.abbr ?? []).filter((x) => x.k.trim()).length > 8 ? 2 : 1)
const stamp = (iso: string) => new Date(iso).toLocaleString('en-US', { timeZone: 'America/Chicago', month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit', second: '2-digit', timeZoneName: 'short' })

type CView = Clause & { stdTitle: string; num: string; sec: number; cur: string; added: boolean; customIdx?: number; off: boolean; modified: boolean; missing: string[]; locked?: boolean; unlocked?: boolean }
type SView = { n: number; title: string; initial?: boolean; clauses: CView[] }
/** AgreementEditor.tsx build(), the parts the printed document uses. */
export function build(doc: DocState) {
  const v = doc.v
  const onCount = phaseRows(doc).filter((r) => r.p.on).length
  const fee = +v.fee || 0
  const FP: Record<string, [string | null, string]> = {
    'Project name': ['projName', v.projName], 'Project address': ['projAddr', v.projAddr], 'Consultants': ['consultants', v.consultants],
    'Number of phases': [null, onCount ? words(onCount, doc.br === 2) + (onCount === 1 ? ' phase' : ' phases') : ''],
    'Days fee is valid': ['validity', v.validity ? words(v.validity, doc.br === 2) : ''], 'Total fee': [null, fee ? money(fee) : ''],
  }
  const secs: SView[] = STANDARD.map((s) => ({ n: s.n, title: s.title, initial: s.initial, clauses: [] as CView[] }))
  const missingIn = (txt: string) => (txt.match(/\{[^}]+\}/g) || []).map((x) => x.slice(1, -1)).filter((l) => FP[l] && !FP[l][1])
  STANDARD.forEach((s, si) => s.clauses.forEach((c) => {
    const standard = doc.terms !== 'custom' && !OPEN_CLAUSES.has(c.id)
    const unlocked = standard && !!doc.unlocked?.includes(c.id)
    const locked = standard && !unlocked
    const off = !locked && !!doc.off[c.id]
    if (doc.br === 2) c = { ...c, std: c.std.replace(/\n/g, '\n\n') }
    const cur = !locked && doc.edits[c.id] !== undefined ? doc.edits[c.id] : c.std
    const t = !locked && doc.titles?.[c.id] !== undefined ? doc.titles[c.id] : c.title
    secs[si].clauses.push({ ...c, title: t, stdTitle: c.title, locked, unlocked, num: c.num ?? c.id, sec: s.n, cur, added: false, off, modified: !locked && ((doc.edits[c.id] !== undefined && doc.edits[c.id] !== c.std) || t !== c.title), missing: off ? [] : missingIn(t + ' ' + cur) })
  }))
  doc.custom.forEach((c, i) => {
    let sec = secs.find((x) => String(x.n) === String(c.sec))
    if (!sec) { sec = { n: secs.length + 1, title: (c.secTitle || c.title).toUpperCase(), clauses: [] }; secs.push(sec) }
    const top = sec.clauses.filter((x) => !x.sub).length
    const id = 'x' + i
    const off = !!doc.off[id]
    sec.clauses.push({ id, title: c.title.replace(/\.?$/, '.'), stdTitle: c.title, std: '', kind: 'text', sub: false, num: `${sec.n}.${top + 1}`, sec: sec.n, cur: c.body, added: true, customIdx: i, off, modified: false, missing: off ? [] : missingIn(c.body) })
  })
  const pctSum = doc.pay.reduce((a, p) => a + (+p.pct || 0), 0)
  const changes = secs.flatMap((s) => s.clauses).filter((c) => c.off || c.modified || c.added)
  return { secs, FP, fee, pctSum, changes, onCount }
}

// ---------------------------------------------------------------- input
export type AgreementSign = {
  initials: Record<string, string>; initImg: Uint8Array | null; sigImg: Uint8Array | null; name: string; title?: string | null; date: string | null
  cert?: { email: string; signedAt: string; ip: string | null; ua: string | null; hash: string; method: string; publishedAt: string | null }
}
export type AgreementPdfData = {
  title: string; doc: DocState; logo: Uint8Array | null; archSig: Uint8Array | null; sign: AgreementSign
  /** project type names for the cover (Settings → Agreement types), code → name */
  types: [string, string][]
}

// ---------------------------------------------------------------- drawing kit (CSS px at 96/in; 1 px = 0.75 pt)
const S = 0.75, PW = 816, PH_ = 1056, MX = 48, MY = 48, CW = 720, PAGE_H = 922, PUSH_AT = 0.75
const BLACK = rgb(0, 0, 0), RED = rgb(0xc4 / 255, 0x16 / 255, 0x1c / 255), FOOT = rgb(0x1d / 255, 0x3b / 255, 0x6e / 255), FAINT = rgb(0.88, 0.88, 0.88), GRAY_BG = rgb(0.9, 0.9, 0.9)
const MAP: Record<string, string> = { '→': '->', '←': '<-', '↳': '', '✓': 'v', '≤': '<=', '≥': '>=', '\u2009': ' ', '\u202f': ' ', '\u00a0': ' ', '\u2011': '-', '\u2212': '-', '\u2013': '–', '\u2014': '—' }
const clean = (s: unknown) => String(s ?? '').replace(/[^\x20-\x7e\u00a0-\u00ff–—‘’“”•…·€]/g, (c) => MAP[c] ?? '')

type Fonts = { r: PDFFont; b: PDFFont; i: PDFFont; bi: PDFFont; mono: PDFFont; serif: PDFFont }
type Seg = { t: string; b?: boolean; i?: boolean; u?: boolean; s?: boolean; color?: RGB; mono?: boolean }
type Piece = { t: string; seg: Seg; w: number; space: boolean }
type Line = { pieces: Piece[]; w: number }

/** A block placed on a page as a whole (printPages.ts never splits p, table, ul, grid, .ag-keep). */
type Block = {
  h: number; mt: number; mb: number
  draw: (p: PDFPage, top: number) => void
  heading?: boolean; secHeading?: boolean; brk?: boolean; sec?: number
}

export async function renderAgreementPdf(d: AgreementPdfData): Promise<Uint8Array> {
  const pdf = await PDFDocument.create()
  pdf.setTitle(clean(d.title)); pdf.setAuthor('Abaya Design Studio'); pdf.setCreator('Abaya Design Studio')
  const F: Fonts = {
    r: await pdf.embedFont(StandardFonts.Helvetica), b: await pdf.embedFont(StandardFonts.HelveticaBold),
    i: await pdf.embedFont(StandardFonts.HelveticaOblique), bi: await pdf.embedFont(StandardFonts.HelveticaBoldOblique),
    mono: await pdf.embedFont(StandardFonts.Courier), serif: await pdf.embedFont(StandardFonts.TimesRoman),
  }
  const img = async (bytes: Uint8Array | null): Promise<PDFImage | null> => {
    if (!bytes || bytes.length < 4) return null
    try {
      if (bytes[0] === 0x89 && bytes[1] === 0x50) return await pdf.embedPng(bytes)
      if (bytes[0] === 0xff && bytes[1] === 0xd8) return await pdf.embedJpg(bytes)
    } catch (e) { console.error('agreement pdf image', e) }
    return null
  }
  const logo = await img(d.logo), archSig = await img(d.archSig), sigImg = await img(d.sign.sigImg), initImg = await img(d.sign.initImg)

  const fontOf = (s: Seg) => (s.mono ? F.mono : s.b && s.i ? F.bi : s.b ? F.b : s.i ? F.i : F.r)
  const X = (x: number) => (MX + x) * S
  const Y = (y: number) => (PH_ - MY - y) * S
  const txt = (p: PDFPage, t: string, x: number, base: number, size: number, f: PDFFont, color: RGB = BLACK) => {
    const c = clean(t); if (c) p.drawText(c, { x: X(x), y: Y(base), size: size * S, font: f, color })
  }
  const hline = (p: PDFPage, x1: number, x2: number, y: number, th = 1, color: RGB = BLACK, dash?: number[]) =>
    p.drawLine({ start: { x: X(x1), y: Y(y) }, end: { x: X(x2), y: Y(y) }, thickness: th * S, color, dashArray: dash })
  const vline = (p: PDFPage, x: number, y1: number, y2: number, th = 1, color: RGB = BLACK) =>
    p.drawLine({ start: { x: X(x), y: Y(y1) }, end: { x: X(x), y: Y(y2) }, thickness: th * S, color })
  const rect = (p: PDFPage, x: number, y: number, w: number, h: number, o: { fill?: RGB; border?: RGB; th?: number }) =>
    p.drawRectangle({ x: X(x), y: Y(y + h), width: w * S, height: h * S, color: o.fill, borderColor: o.border, borderWidth: o.border ? (o.th ?? 1) * S : undefined })
  /** image fitted into max w × h, keeping its proportions; (x, bottom) is its lower-left corner */
  const pic = (p: PDFPage, im: PDFImage, x: number, bottom: number, maxW: number, maxH: number, center = false) => {
    const k = Math.min(maxW / im.width, maxH / im.height, 1e9)
    const w = im.width * k, h = im.height * k
    p.drawImage(im, { x: X(center ? x - w / 2 : x), y: Y(bottom), width: w * S, height: h * S })
    return { w, h }
  }

  // rich text → lines (words never split; a word wider than the line overflows, as in the browser)
  const wrapSegs = (segs: Seg[], width: number, size: number): Line[] => {
    const out: Line[] = []; let cur: Piece[] = []; let w = 0
    const flush = () => { while (cur.length && cur[cur.length - 1].space) { w -= cur[cur.length - 1].w; cur.pop() } out.push({ pieces: cur, w }); cur = []; w = 0 }
    for (const s of segs) for (const part of clean(s.t).split(/( +)/)) {
      if (!part) continue
      const space = /^ +$/.test(part)
      const pw = fontOf(s).widthOfTextAtSize(part, size)
      if (space && !cur.length) continue
      if (!space && w + pw > width + 0.01 && cur.some((x) => !x.space)) flush()
      cur.push({ t: part, seg: s, w: pw, space }); w += pw
    }
    flush()
    return out
  }
  /** baseline offset in a line box, as browsers place Arial: half-leading around ascent 0.905 + descent 0.212 */
  const baseIn = (lh: number, size: number) => (lh - 1.117 * size) / 2 + 0.905 * size
  const same = (a: Seg, b: Seg) => a === b || (fontOf(a) === fontOf(b) && !!a.u === !!b.u && !!a.s === !!b.s && (a.color ?? BLACK) === (b.color ?? BLACK))
  const drawLines = (p: PDFPage, ls: Line[], x: number, top: number, width: number, size: number, lh: number, align: 'left' | 'center' | 'right' = 'left') => {
    ls.forEach((l, li) => {
      let cx = x + (align === 'center' ? (width - l.w) / 2 : align === 'right' ? width - l.w : 0)
      const base = top + li * lh + baseIn(lh, size)
      // one drawText per run of the same style, spaces included, so copied or searched text keeps its spaces
      for (let i = 0; i < l.pieces.length;) {
        const seg = l.pieces[i].seg; let t = '', w = 0
        while (i < l.pieces.length && same(l.pieces[i].seg, seg)) { t += l.pieces[i].t; w += l.pieces[i].w; i++ }
        const color = seg.color ?? BLACK
        if (t.trim()) txt(p, t, cx, base, size, fontOf(seg), color)
        if (seg.u) hline(p, cx, cx + w, base + size * 0.12, Math.max(0.8, size / 14), color)
        if (seg.s) hline(p, cx, cx + w, base - size * 0.3, Math.max(0.8, size / 14), color)
        cx += w
      }
    })
  }
  /** a paragraph block */
  const para = (segs: Seg[], o: { x?: number; width?: number; size?: number; lh?: number; mt?: number; mb?: number; align?: 'left' | 'center' | 'right'; heading?: boolean } = {}): Block => {
    const size = o.size ?? 13, lh = o.lh ?? size * 1.38, x = o.x ?? 0, width = o.width ?? CW - x
    const ls = wrapSegs(segs, width, size)
    return { h: ls.length * lh, mt: o.mt ?? 0, mb: o.mb ?? 10, heading: o.heading, draw: (p, top) => drawLines(p, ls, x, top, width, size, lh, o.align) }
  }
  const plain = (t: string, more: Partial<Seg> = {}): Seg[] => [{ t, ...more }]
  /** a bulleted list (ul: padding-left 22, li margin-bottom 3) as one block */
  const bullets = (items: Seg[][], x: number, width: number, size = 13, pad = 22, padTop = 0, padBottom = 0) => {
    const lh = size * 1.38
    const laid = items.map((segs) => wrapSegs(segs, width - pad, size))
    const h = padTop + laid.reduce((a, ls) => a + ls.length * lh + 3, 0) + padBottom
    const draw = (p: PDFPage, top: number) => {
      let y = top + padTop
      laid.forEach((ls) => {
        txt(p, '•', x + pad - 12, y + baseIn(lh, size), size, F.r)
        drawLines(p, ls, x + pad, y, width - pad, size, lh); y += ls.length * lh + 3
      })
    }
    return { h, draw }
  }

  // ---------------------------------------------------------------- the document (Document() in AgreementEditor.tsx, draft = false)
  const doc = d.doc, v = doc.v, model = build(doc), FP = model.FP, fee = model.fee
  const longDate = longDateOf(v.date)
  const br2 = doc.br === 2
  const showMarks = doc.marks === 'text', changesIn = doc.marks ?? 'none'
  const breaks = doc.pb ?? []
  const hasBreak = (id: string) => breaks.includes(id)
  const lineMb = (i: number, n: number) => (br2 ? (i === n - 1 ? 10 : 0) : 10)
  type TSeg = { t: string; k: Run['k']; fp?: string }
  const toParas = (runs: Run[], force = false) => {
    const sm = force || showMarks
    const paras: TSeg[][] = [[]]
    const merged: Run[] = []
    runs.forEach((r) => {
      const last = merged[merged.length - 1]
      if (last && r.t !== '\n' && last.t !== '\n' && last.k === r.k) last.t += r.t
      else merged.push({ ...r })
    })
    merged.forEach((r) => {
      if (r.t === '\n') { if (!(r.k === 'del' && !sm)) paras.push([]); return }
      if (r.k === 'del' && !sm) return
      r.t.split(/(\{[^}]+\})/).filter((x) => x !== '').forEach((piece) => {
        const m = /^\{([^}]+)\}$/.exec(piece)
        paras[paras.length - 1].push(m && FP[m[1]] ? { t: piece, k: r.k, fp: m[1] } : { t: piece, k: r.k })
      })
    })
    if (!br2) return paras.filter((p) => p.length)
    while (paras.length && !paras[0].length) paras.shift()
    while (paras.length && !paras[paras.length - 1].length) paras.pop()
    return paras.map((p) => (p.length ? p : [{ t: '\u00a0', k: 'same' as const }]))
  }
  /** Segs(): additions underlined and deletions struck through when marks show; a blank fill point prints red "[label]" */
  const segsOf = (ts: TSeg[], force = false, base: Partial<Seg> = {}): Seg[] => ts.map((s) => {
    const sm = force || showMarks
    const u = s.k === 'add' && sm, st = s.k === 'del'
    if (s.fp) { const val = FP[s.fp][1]; return val ? { ...base, t: val, u, s: st } : { ...base, t: `[${s.fp}]`, u, s: st, i: true, color: RED } }
    return { ...base, t: s.t, u, s: st }
  })
  const runsOf = (c: CView): Run[] => c.added ? tok(c.cur, br2).map((t) => ({ t, k: 'add' as const })) : c.modified ? diff(c.std, c.cur, br2) : tok(c.cur, br2).map((t) => ({ t, k: 'same' as const }))
  const pad = (ts: TSeg[]) => /^\([a-z]\)/.test(ts.map((s) => s.t).join('').trim()) ? 28 : 0
  const chipBuilt = doc.pay.length > 0 && doc.pay.every((x) => (x.phases?.length ?? 0) > 0)
  const payAmount = (p: { pct: string; phases?: string[] }) => chipBuilt && p.phases?.length && doc.split
    ? Math.round(p.phases.reduce((a, k) => a + fee * (+(doc.split?.[k] ?? 0) || 0) / 100, 0) * 100) / 100
    : fee * (+p.pct || 0) / 100
  const typeNames = (val: string | undefined) => { const codes = (val ?? '').split(',').map((x) => x.trim()); return d.types.filter(([c]) => codes.includes(c)).map(([, n]) => n).join(', ') }
  const firmName = v.firmName || FIRM_NAME_BEFORE_2026_12

  const B: Block[] = []
  const push = (b: Block) => { B.push(b); return b }

  // header: logo, firm block, 2px rule
  {
    const fl = [firmName, '215 S Denton Tap Road, Suite 215', 'Coppell, Texas 75019', 'info@abayadesignstudio.com', 'Abayadesignstudio.com']
    const lh = 12 * 1.35, inner = Math.max(74, fl.length * lh)
    push({ h: inner + 18 + 2, mt: 0, mb: 0, draw: (p, top) => {
      const lt = top + (inner - 74) / 2
      let bw = 170
      if (logo) { const k = Math.min(260 / logo.width, 74 / logo.height); bw = pic(p, logo, 0, lt + 37 + logo.height * k / 2, 260, 74).w }
      else {
        rect(p, 0, lt, 170, 74, { fill: rgb(0x02 / 255, 0x25 / 255, 0x3d / 255) })
        const cream = rgb(0xed / 255, 0xe6 / 255, 0xd6 / 255)
        const a = 'A B A Y A', b = 'D E S I G N   S T U D I O'
        txt(p, a, 85 - F.serif.widthOfTextAtSize(a, 26) / 2, lt + 44, 26, F.serif, cream)
        txt(p, b, 85 - F.serif.widthOfTextAtSize(b, 9) / 2, lt + 60, 9, F.serif, cream)
      }
      const tx = bw + 16, tt = top + (inner - fl.length * lh) / 2
      fl.forEach((l, i) => txt(p, l, tx, tt + i * lh + baseIn(lh, 12), 12, i === 0 ? F.b : F.r))
      hline(p, 0, CW, top + inner + 18 + 1, 2)
    } })
  }
  // modifications notice
  if (changesIn !== 'none') {
    const report = model.changes
    const notice = report.length
      ? `This Agreement is based on the Abaya Design Studio standard form. ${report.length} ${report.length === 1 ? 'change was' : 'changes were'} made to the standard text${changesIn === 'text' ? '; additions are underlined and deletions are struck through, and every change is also listed' : '; every change is listed'} in the Modifications Report at the end of this document.`
      : 'This Agreement uses the Abaya Design Studio standard form without changes to its text.'
    const ls = wrapSegs([{ t: 'MODIFICATIONS:', b: true }, { t: ' ' + notice }], CW - 22, 11), lh = 11 * 1.35
    push({ h: ls.length * lh + 18, mt: 14, mb: 0, draw: (p, top) => { rect(p, 0, top, CW, ls.length * lh + 18, { border: BLACK }); drawLines(p, ls, 11, top + 9, CW - 22, 11, lh) } })
  }
  push({ ...para(plain('Standard Agreement between Owner and Architect', { b: true }), { size: 19, mt: 18, mb: 0 }), heading: true })
  push(para([{ t: 'This Agreement is made ', i: true }, longDate ? { t: longDate, i: true } : { t: '[Agreement date]', i: true, color: RED }, { t: ' between…', i: true }], { size: 15, mt: 2, mb: 16 }))

  // ag-box table: underlined label column (no border) and light-bordered value cells
  const boxTable = (rows: [string, Seg[][]][], width: number, size: number) => {
    const lh = size * 1.38
    const kw = Math.max(...rows.map(([k]) => F.r.widthOfTextAtSize(clean(k), size))) + 6
    const vmax = Math.max(1, ...rows.flatMap(([, vs]) => vs.map((segs) => segs.reduce((a, s) => a + fontOf(s).widthOfTextAtSize(clean(s.t), size), 0)))) + 12
    const vw = Math.min(vmax, width - kw)
    const laid = rows.map(([k, vs]) => {
      const vl = vs.flatMap((segs) => wrapSegs(segs, vw - 12, size))
      return { k, vl, h: Math.max(1, vl.length) * lh + 4 }
    })
    return { h: laid.reduce((a, r) => a + r.h, 0), w: kw + vw, draw: (p: PDFPage, x: number, top: number) => {
      let y = top
      for (const r of laid) {
        drawLines(p, wrapSegs(plain(r.k, { u: true }), kw, size), x, y + 2, kw, size, lh)
        rect(p, x + kw, y, vw, r.h, { border: FAINT })
        drawLines(p, r.vl, x + kw + 6, y + 2, vw - 12, size, lh)
        y += r.h
      }
    } }
  }
  const vals = (ts: string[]) => ts.filter((t) => t !== '' && t != null).map((t) => plain(t))
  // Owner | Architect
  {
    const size = 12.5, lh = size * 1.38, colL = (CW - 24) * 1.1 / 2.1, colR = CW - 24 - colL, xr = colL + 24
    const owner = boxTable([['Name', v.ownerName ? vals([v.ownerName]) : [plain('[Owner name]', { i: true, color: RED })]], ['Business Address:', vals(lines(v.ownerAddr))], ['Telephone', vals([v.ownerPhone])], ['Email', vals(lines(v.ownerEmail))]], colL, size)
    const arch = wrapSegs([{ t: 'Name:', u: true }, { t: ' ' + firmName }], colR, size).concat(wrapSegs([{ t: 'Business Address:', u: true }, { t: ' 215 S Denton Tap Rd, Suite 215, Coppell, Texas 75019' }], colR, size))
    const contacts = lines(v.archContacts).flatMap((t) => wrapSegs(plain(t), colR, size))
    const hl = lh + 4 + owner.h, hr = lh + 4 + (arch.length + contacts.length) * lh
    push({ h: Math.max(hl, hr), mt: 0, mb: 0, draw: (p, top) => {
      drawLines(p, wrapSegs(plain('Owner:', { b: true }), colL, size), 0, top, colL, size, lh)
      owner.draw(p, 0, top + lh + 4)
      drawLines(p, wrapSegs(plain('Architect:', { b: true }), colR, size), xr, top, colR, size, lh)
      drawLines(p, [...arch, ...contacts], xr, top + lh + 4, colR, size, lh)
    } })
  }
  push(para(plain('For the Project…', { b: true, i: true }), { mt: 16, mb: 6 }))
  push(para(plain('Project:', { b: true }), { mb: 4 }))
  {
    const t = boxTable([['Name:', vals([v.projName])], ['Address:', vals([v.projAddr])], ['Size:', vals([v.projSize])], ['Type:', vals([v.projTypeText || typeNames(v.projType)])]], 520, 12.5)
    push({ h: t.h, mt: 0, mb: 0, draw: (p, top) => t.draw(p, 0, top) })
  }

  // table of contents (page numbers filled in after layout)
  const toc: Record<number, number> = {}
  const h2Top = (title: string, size: number, mt: number): Block => {
    const lh = size * 1.38
    return { h: 14 + 2 + lh, mt, mb: 8, heading: true, draw: (p, top) => { hline(p, 0, CW, top + 1, 2); drawLines(p, wrapSegs(plain(title, { b: true }), CW, size), 0, top + 16, CW, size, lh, 'center') } }
  }
  push(h2Top('TABLE OF CONTENTS', 13, 30))
  model.secs.forEach((s, i, a) => {
    const size = 12, lh = size * 1.38, label = `SECTION ${s.n} - ${s.title}`
    push({ h: lh, mt: 0, mb: i === a.length - 1 ? 10 : 3, draw: (p, top) => {
      const base = top + baseIn(lh, size), lw = F.r.widthOfTextAtSize(clean(label), size)
      txt(p, label, 0, base, size, F.r)
      const pg = String(toc[s.n] ?? ''), pw = Math.max(18, F.r.widthOfTextAtSize(pg, size))
      txt(p, pg, CW - F.r.widthOfTextAtSize(pg, size), base, size, F.r)
      if (CW - pw - 6 > lw + 6) hline(p, lw + 6, CW - pw - 6, top + lh - 4, 1.2, BLACK, [0.9, 1.8])
    } })
  })
  // abbreviations
  {
    const its = (doc.abbr ?? []).filter((x) => x.k.trim())
    if (its.length) {
      const cols = abbrCols(doc), per = Math.ceil(its.length / cols)
      const groups = cols === 2 ? [its.slice(0, per), its.slice(per)] : [its]
      const size = 12, lh = size * 1.38, gw = cols === 2 ? (CW - 28) / 2 : CW
      const laid = groups.map((g) => g.map((x) => ({ k: wrapSegs(plain(x.k, { b: true }), 56, size), v: wrapSegs(plain(x.v), gw - 64, size) })).map((r) => ({ ...r, h: Math.max(r.k.length, r.v.length) * lh + 4 })))
      const head = h2Top('ABBREVIATIONS', 13, 0)
      const th = Math.max(...laid.map((g) => g.reduce((a, r) => a + r.h, 0)))
      push({ h: head.h + 8 + th, mt: 22, mb: 0, draw: (p, top) => {
        head.draw(p, top)
        laid.forEach((g, gi) => { let y = top + head.h + 8; const x = gi * (gw + 28); g.forEach((r) => { drawLines(p, r.k, x, y + 2, 56, size, lh); drawLines(p, r.v, x + 64, y + 2, gw - 64, size, lh); y += r.h }) })
      } })
    }
  }

  // ruled tables (rates, prints): centered, gray heading row
  const ruled = (head: string[], rows: string[][], width: number, x0: number, avail: number) => {
    const size = 13, lh = size * 1.38, rh = lh + 8, cw = width / head.length, x = x0 + (avail - width) / 2
    return { h: rh * (rows.length + 1), draw: (p: PDFPage, top: number) => {
      rect(p, x, top, width, rh, { fill: GRAY_BG })
      ;[head, ...rows].forEach((r, ri) => r.forEach((c, ci) => {
        rect(p, x + ci * cw, top + ri * rh, cw, rh, { border: BLACK })
        drawLines(p, wrapSegs(plain(c, ri === 0 ? { b: true } : {}), cw - 20, size), x + ci * cw + 10, top + ri * rh + 4, cw - 20, size, lh, 'center')
      }))
    } }
  }

  const special = (c: CView, x: number): Block[] => {
    const avail = CW - x
    if (c.kind === 'program') {
      const out: Block[] = [], xi = x + 28, w = avail - 28
      if (v.progTitle) out.push(para(plain(v.progTitle, { b: true }), { x: xi, width: w }))
      const intro = br2 ? parasOf(v.progIntro) : lines(v.progIntro)
      intro.forEach((t, i, a) => out.push(para(plain(t), { x: xi, width: w, mb: lineMb(i, a.length) })))
      if (lines(v.progItems).length) {
        out.push(para(plain('The Project shall include:'), { x: xi, width: w }))
        const items = lines(v.progItems).map((t): Seg[] => { const k = t.indexOf(':'); return k > 0 ? [{ t: t.slice(0, k + 1), b: true }, { t: t.slice(k + 1) }] : [{ t }] })
        const bl = bullets(items, xi, w); out.push({ ...bl, mt: 4, mb: 10 })
      }
      if (out.length) { out[0].mt = Math.max(out[0].mt, 8); out[out.length - 1].mb = Math.max(out[out.length - 1].mb, 8) }
      return out
    }
    if (c.kind === 'phases') return numberedPhases(doc).filter((r) => r.shown).map((r): Block => {
      const ph = r.p, xi = x + 24, w = avail - 24
      const rep = (t: string) => t.replace(/\[meetings\]/g, words(ph.meet, br2)).replace(/\[revisions\]/g, words(ph.rev, br2))
      const headSegs: Seg[] = [{ t: `${r.label || '2.11.—'} ${r.name.toUpperCase()}${r.ab ? ` (${r.ab})` : ''}`, b: true }, ...(!ph.on ? [{ t: ' Intentionally omitted.' }] : [])]
      const hd = wrapSegs(headSegs, w, 13), lh = 13 * 1.38
      let tableH = 0, tbl: ((p: PDFPage, top: number) => void) | null = null
      if (ph.on) {
        const c1 = w * 2.1 / 3.1, c2 = w - c1
        // ul cells: padding 8px 10px 8px 26px
        const sc2 = bullets(lines(ph.scope).map((t) => plain(rep(t))), xi, c1 - 10, 13, 26, 8, 5)
        const dl2 = bullets(lines(ph.deliv).map((t) => plain(t)), xi + c1, c2 - 10, 13, 26, 8, 5)
        const hh = lh + 8, bh = Math.max(sc2.h, dl2.h)
        tableH = hh + bh + 10
        tbl = (p, top) => {
          rect(p, xi, top, w, hh + bh, { border: BLACK }); vline(p, xi + c1, top, top + hh + bh); hline(p, xi, xi + w, top + hh)
          drawLines(p, wrapSegs(plain('SCOPE', { b: true }), c1 - 16, 13), xi + 8, top + 4, c1 - 16, 13, lh, 'center')
          drawLines(p, wrapSegs(plain('DELIVERABLES', { b: true }), c2 - 16, 13), xi + c1 + 8, top + 4, c2 - 16, 13, lh, 'center')
          sc2.draw(p, top + hh); dl2.draw(p, top + hh)
        }
      }
      const notes = ph.on ? (br2 ? parasOf(ph.note ?? '') : lines(ph.note ?? '')).map((t, k, a) => ({ ls: wrapSegs(plain(rep(t)), w, 13), mb: lineMb(k, a.length) })) : []
      const notesH = notes.reduce((a, n) => a + n.ls.length * lh + n.mb, 0)
      return { h: hd.length * lh + 10 + tableH + notesH, mt: 10, mb: 0, brk: hasBreak('p' + r.key), draw: (p, top) => {
        drawLines(p, hd, xi, top, w, 13, lh); let y = top + hd.length * lh + 10
        if (tbl) { tbl(p, y); y += tableH }
        for (const n of notes) { drawLines(p, n.ls, xi, y, w, 13, lh); y += n.ls.length * lh + n.mb }
      } }
    })
    if (c.kind === 'excluded') { const bl = bullets(doc.ex.filter((e) => e.on).map((e) => plain(e.t)), x, avail); return [{ ...bl, mt: 4, mb: 10 }] }
    if (c.kind === 'fees') {
      const size = 13, lh = size * 1.38, cA = avail - 170
      const rows = doc.pay.map((p) => {
        const l1 = wrapSegs([{ t: p.label, b: true }, ...(p.due ? [{ t: ' - ', b: true }, { t: p.due, b: true, i: true }] : [])], cA - 16, size)
        const l2 = p.phase ? wrapSegs(plain('Phase: ' + p.phase), cA - 16, size) : []
        return { ls: [...l1, ...l2], pct: `${Math.round((+p.pct || 0) * 100) / 100}%`, amt: money(payAmount(p)), bold: false }
      })
      const pctOk = Math.abs(model.pctSum - 100) < 0.01
      const its = (doc.cfee?.show ? doc.cfee.items : []).filter((it) => it.label.trim() && +it.amount > 0)
      const sum = its.reduce((a, it) => a + (+it.amount || 0), 0)
      const note = its.length ? wrapSegs(plain(`The Total Fee includes ${its.map((it) => `${it.label.trim()}, ${money(+it.amount)}`).join('; ')}; and the Architect’s services, ${money(fee - sum)}.`), avail - 16, size) : []
      const rowsH = rows.reduce((a, r) => a + r.ls.length * lh + 10, 0), totH = lh + 10, noteH = note.length ? note.length * lh + 12 : 0
      return [{ h: rowsH + totH + noteH, mt: 6, mb: 10, draw: (p, top) => {
        let y = top
        const row = (ls: Line[], pct: string, amt: string, bold: boolean, pctColor?: RGB) => {
          const h = Math.max(1, ls.length) * lh + 10
          rect(p, x, y, avail, h, { border: BLACK }); vline(p, x + cA, y, y + h); vline(p, x + cA + 60, y, y + h)
          drawLines(p, ls, x + 8, y + 5, cA - 16, size, lh, bold ? 'right' : 'left')
          txt(p, pct, x + cA + 52 - F.b.widthOfTextAtSize(clean(pct), size), y + 5 + baseIn(lh, size), size, F.b, pctColor)
          const af = bold ? F.b : F.r
          txt(p, amt, x + avail - 8 - af.widthOfTextAtSize(clean(amt), size), y + 5 + baseIn(lh, size), size, af)
          y += h
        }
        rows.forEach((r) => row(r.ls, r.pct, r.amt, false))
        row(wrapSegs(plain('Total Fee:', { b: true }), cA - 16, size), `${Math.round(model.pctSum * 100) / 100}%`, money(fee), true, pctOk ? undefined : RED)
        if (note.length) { rect(p, x, y, avail, noteH, { border: BLACK }); drawLines(p, note, x + 8, y + 6, avail - 16, size, lh) }
      } }]
    }
    if (c.kind === 'dispute') {
      const opt = v.dispute === 'a' ? '(a) Arbitration: by binding arbitration administered by the AAA in accordance with the AAA Construction Industry Arbitration Rules in effect on the date of the request for arbitration; or'
        : v.dispute === 'b' ? '(b) Litigation: in a court of competent jurisdiction.' : ''
      if (!opt) return []
      const size = 13, lh = size * 1.38, bx = 13, xi = x + 28
      const ls = wrapSegs(plain(opt), avail - 28 - bx - 4, size)
      // first line carries a checked box (☒), drawn
      return [{ h: ls.length * lh, mt: 0, mb: 10, draw: (p, top) => {
        const bt = top + (lh - 10) / 2
        rect(p, xi, bt, 10, 10, { border: BLACK }); hline(p, xi, xi, bt)
        p.drawLine({ start: { x: X(xi + 1.5), y: Y(bt + 1.5) }, end: { x: X(xi + 8.5), y: Y(bt + 8.5) }, thickness: 0.9 * S, color: BLACK })
        p.drawLine({ start: { x: X(xi + 8.5), y: Y(bt + 1.5) }, end: { x: X(xi + 1.5), y: Y(bt + 8.5) }, thickness: 0.9 * S, color: BLACK })
        drawLines(p, ls, xi + bx + 4, top, avail - 28 - bx - 4, size, lh)
      } }]
    }
    if (c.kind === 'rates') {
      const t = ruled(['Role', 'Hourly Rate'], [['Principal', v.rP], ['Project Architect', v.rPA], ['Designer', v.rD]].map(([r, a]) => [r, `${money(a)}/hr`]), 360, x, avail)
      const out: Block[] = [{ h: t.h, mt: 6, mb: 12, draw: (p, top) => t.draw(p, top) }]
      if (hasConsultants(v.consultants)) out.push(para(plain(`Additional Services provided by the Architect’s consultants shall be compensated at the amounts billed to the Architect for such services plus ${markupText(v.cMult)} for the Architect’s coordination and administration.`), { x, width: avail, mt: 10 }))
      return out
    }
    if (c.kind === 'prints') {
      const t = ruled(['Size', 'Color', 'Black & White'], [['11” x 17”', 2, 1], ['18” x 24”', 5, 2], ['24” x 36”', 10, 5], ['36” x 48”', 20, 10]].map(([s, c1, c2]) => [String(s), `$${c1} / per sheet`, `$${c2} / per sheet`]), 460, x, avail)
      return [{ h: t.h, mt: 6, mb: 12, draw: (p, top) => t.draw(p, top) },
        para(plain(`No expense beyond the compensation mentioned above (${money(fee)}) will be incurred by the Owner unless the Owner approves a written proposal for Additional Services from the Architect. No Additional Services will be performed by the Architect without such written consent.`), { x, width: avail })]
    }
    return []
  }

  // sections
  for (const s of model.secs) {
    const first = B.length
    const size = 14.5, lh = size * 1.38
    push({ h: lh + 8, mt: 24, mb: 12, heading: true, secHeading: true, sec: s.n, brk: hasBreak('s' + s.n), draw: (p, top) => {
      drawLines(p, wrapSegs(plain(`SECTION ${s.n} - ${s.title}`, { b: true }), CW, size), 0, top, CW, size, lh, 'center'); hline(p, 0, CW, top + lh + 7, 2)
    } })
    for (const c of s.clauses) {
      const x = c.sub ? 22 : 0, w = CW - x
      const omitted = c.off
      const titleTs = toParas(tok(c.title).map((t) => ({ t, k: c.added ? 'add' as const : 'same' as const })))[0] || []
      const tb = push(para([{ t: c.num + ' ', b: true }, ...segsOf(titleTs, false, { b: true }), ...(omitted ? [{ t: ' Intentionally omitted.' }] : [])], { x, width: w, mb: 2, heading: true }))
      if (hasBreak('c' + c.id)) tb.brk = true
      const startLen = B.length
      if (!omitted) {
        toParas(runsOf(c)).forEach((ts, i, a) => { const pl = pad(ts); push(para(segsOf(ts), { x: x + pl, width: w - pl, mb: lineMb(i, a.length) })) })
        special(c, x).forEach(push)
      }
      const last = B[B.length - 1]
      if (B.length === startLen) tb.mb = Math.max(tb.mb, 12); else last.mb = Math.max(last.mb, 12)
    }
    // Owner initial line, every section
    {
      const at = d.sign.initials[String(s.n)]
      const lab = 'Initial: ', lw = F.r.widthOfTextAtSize(lab, 13)
      push({ h: 32, mt: 14, mb: 18, draw: (p, top) => {
        const bx = CW - 120
        txt(p, lab, bx - lw, top + 30 - 3, 13, F.r); hline(p, bx, CW, top + 30.5)
        if (at && initImg) pic(p, initImg, bx + 60, top + 29, 110, 30, true)
      } })
    }
    B[first].mt = 24
  }

  // signature block
  {
    const size = 13, lh = size * 1.38, col = (CW - 30) / 2, xr = col + 30
    const ownerDate = d.sign.date ? longDateOf(d.sign.date.slice(0, 10)) : ''
    const nameLine = d.sign.sigImg && d.sign.name ? `${d.sign.name}${d.sign.title ? `, ${d.sign.title}` : ''}` : ''
    const signerLs = wrapSegs(plain(v.signer || ''), 230, size)
    const leftH = lh + 10 + 64 + 4 + Math.max(1, signerLs.length) * lh
    const rightH = lh + 10 + 64 + 4 + lh + 30 + (nameLine ? lh + 2 : 0) + 4 + lh
    push({ h: 16 + 2 + Math.max(leftH, rightH), mt: 26, mb: 0, draw: (p, top) => {
      hline(p, 0, CW, top + 1, 2)
      let y = top + 18
      txt(p, `Date: ${longDate}`, 0, y + baseIn(lh, size), size, F.r)
      if (archSig) pic(p, archSig, 4, y + lh + 10 + 64, 226, 62)
      hline(p, 0, 230, y + lh + 10 + 64 + 0.5)
      drawLines(p, signerLs, 0, y + lh + 10 + 64 + 4, 230, size, lh)
      txt(p, `Date: ${ownerDate}`, xr, y + baseIn(lh, size), size, F.r)
      if (sigImg) pic(p, sigImg, xr + 4, y + lh + 10 + 64, 226, 62)
      y += lh + 10 + 64
      hline(p, xr, CW, y + 0.5); txt(p, 'Owner (Signature)', xr, y + 4 + baseIn(lh, size), size, F.r); y += 4 + lh + 30
      if (nameLine) { txt(p, nameLine, xr, y + baseIn(lh, size), size, F.r); y += lh + 2 }
      hline(p, xr, CW, y + 0.5); txt(p, 'Owner (Print)', xr, y + 4 + baseIn(lh, size), size, F.r)
    } })
  }
  push(para(plain('If you have any further questions, please do not hesitate to contact us!', { i: true }), { mt: 18, mb: 10, align: 'center' }))
  {
    const lh = 13 * 1.38
    push({ h: 8 + lh, mt: 6, mb: 0, draw: (p, top) => { hline(p, 0, CW, top + 1, 2); drawLines(p, wrapSegs(plain('END OF DOCUMENT', { b: true }), CW, 13), 0, top + 8, CW, 13, lh, 'center') } })
  }

  // certificate of electronic signature
  const cert = d.sign.cert
  if (cert) {
    const h2 = (t: string): Block => { const lh = 14.5 * 1.38; return { h: 18 + 2 + lh + 8, mt: 36, mb: 8, heading: true, brk: true, draw: (p, top) => { hline(p, 0, CW, top + 1, 2); drawLines(p, wrapSegs(plain(t, { b: true }), CW, 14.5), 0, top + 18, CW, 14.5, 14.5 * 1.38, 'center'); hline(p, 0, CW, top + 18 + 14.5 * 1.38 + 7, 2) } } }
    push(h2('CERTIFICATE OF ELECTRONIC SIGNATURE'))
    push(para(plain('This Agreement was signed electronically in the Abaya Design Studio client portal. The signer consented to sign electronically and initialed each section before signing.'), { size: 12 }))
    const signer = `${d.sign.name}${d.sign.title ? `, ${d.sign.title}` : ''}`
    const rows: [string, string[]][] = [['Signer', [signer]], ['Signed in as', [`${cert.email} (portal sign-in by email)`]]]
    if (cert.publishedAt) rows.push(['Sent for signature', [stamp(cert.publishedAt)]])
    Object.entries(d.sign.initials).sort((a, b) => +a[0] - +b[0]).forEach(([n, at]) => rows.push([`Section ${n} initialed`, [stamp(at)]]))
    rows.push(['Signed', [stamp(cert.signedAt)]])
    const sigIdx = rows.length
    rows.push(['Signature', [cert.method === 'style' ? 'Typed name in a chosen style' : cert.method === 'draw' ? 'Drawn by the signer' : 'Image uploaded by the signer']])
    rows.push(['IP address', [cert.ip || '—']], ['Device', [cert.ua || '—']], ['Document fingerprint (SHA-256)', [cert.hash]])
    // full-width table; the signature row has room for the image
    const size = 12, lh = size * 1.38
    const kw = Math.max(...rows.map(([k]) => F.r.widthOfTextAtSize(k, size))) + 6, vw = CW - kw
    const laid = rows.map(([k, vs], ri) => {
      const mono = ri === rows.length - 1
      const vl = vs.flatMap((t) => wrapLong(t, vw - 12, mono ? F.mono : F.r, mono ? 10.5 : size))
      const vlh = mono ? 10.5 * 1.38 : lh
      return { k, vl, mono, vlh, h: vl.length * vlh + 4 + (ri === sigIdx && sigImg ? 44 : 0) }
    })
    push({ h: laid.reduce((a, r) => a + r.h, 0), mt: 0, mb: 10, draw: (p, top) => {
      let y = top
      laid.forEach((r, ri) => {
        drawLines(p, wrapSegs(plain(r.k, { u: true }), kw, size), 0, y + 2, kw, size, lh)
        rect(p, kw, y, vw, r.h, { border: FAINT })
        r.vl.forEach((t, i) => txt(p, t, kw + 6, y + 2 + i * r.vlh + baseIn(r.vlh, r.mono ? 10.5 : size), r.mono ? 10.5 : size, r.mono ? F.mono : F.r))
        if (ri === sigIdx && sigImg) pic(p, sigImg, kw + 6, y + 2 + r.vl.length * r.vlh + 44, 300, 40)
        y += r.h
      })
    } })
    push(para(plain('The fingerprint was recorded when the Agreement was sent and checked again at signing; any change to the text would change it.', { i: true }), { size: 12, mt: 8 }))
  }

  // modifications report
  if (changesIn !== 'none' && model.changes.length) {
    const lh = 14.5 * 1.38
    push({ h: 18 + 2 + lh + 8, mt: 36, mb: 8, heading: true, brk: true, draw: (p, top) => { hline(p, 0, CW, top + 1, 2); drawLines(p, wrapSegs(plain('MODIFICATIONS REPORT', { b: true }), CW, 14.5), 0, top + 18, CW, 14.5, lh, 'center'); hline(p, 0, CW, top + 18 + lh + 7, 2) } })
    push(para(plain('Changes to the Abaya Design Studio standard form text. Additions are underlined; deletions are struck through.', { i: true }), { size: 12, align: 'center' }))
    for (const c of model.changes) {
      push(para(plain(`${c.num} ${c.title.replace(/\{[^}]+\}/g, '…')}`, { b: true }), { mb: 2 }))
      const tail = push(para(plain(c.off ? 'Deleted in full (intentionally omitted).' : c.added ? 'Added (not part of the standard form):' : 'Standard text revised:', { i: true }), { mb: 4 }))
      let last = tail
      if (!c.off) toParas(runsOf(c), true).forEach((ts) => { last = push(para(segsOf(ts, true), { x: 18 })) })
      last.mb = Math.max(last.mb, 12)
    }
  }

  // ---------------------------------------------------------------- pagination (printPages.ts buildPages)
  type Placed = { b: Block; page: number; top: number }
  const placed: Placed[] = []
  let page = 0, y = 0, used = 0, prevMb = 0
  const startPage = () => { page++; y = 0; used = 0; prevMb = 0 }
  startPage()
  for (let i = 0; i < B.length; i++) {
    const group = [B[i]]
    while (group[group.length - 1].heading && i + 1 < B.length) group.push(B[++i])
    if (used > 0 && group[0].brk) startPage()
    const lay = () => {
      let yy = y, pm = prevMb; const tops: number[] = []
      group.forEach((b, k) => { yy += k === 0 && used === 0 ? b.mt : Math.max(pm, b.mt); tops.push(yy); yy += b.h; pm = b.mb })
      return { tops, end: yy, pm }
    }
    let r = lay()
    const tooLow = used > 0 && !!group[0].secHeading && r.tops[0] > PAGE_H * PUSH_AT
    if (used > 0 && (r.end > PAGE_H || tooLow)) { startPage(); r = lay() }
    group.forEach((b, k) => { placed.push({ b, page, top: r.tops[k] }); if (b.sec != null) toc[b.sec] ??= page })
    y = r.end; prevMb = r.pm; used += group.length
  }
  const pages: PDFPage[] = []
  for (let n = 1; n <= page; n++) pages.push(pdf.addPage([PW * S, PH_ * S]))
  for (const pl of placed) pl.b.draw(pages[pl.page - 1], pl.top)
  pages.forEach((p, i) => {
    const t = `ABAYA DESIGN STUDIO | ${i + 1}`, fw = F.b.widthOfTextAtSize(t, 11)
    txt(p, t, (CW - fw) / 2, 956 - 4, 11, F.b, FOOT)
  })
  return await pdf.save()

  /** break a long unspaced value (fingerprint, device string) anywhere, like word-break: break-all */
  function wrapLong(t: string, width: number, f: PDFFont, size: number): string[] {
    const out: string[] = []
    for (const w of wrapSegs(plain(t, f === F.mono ? { mono: true } : {}), width, size).map((l) => l.pieces.map((p) => p.t).join(''))) {
      let cur = ''
      for (const ch of w) { if (cur && f.widthOfTextAtSize(clean(cur + ch), size) > width) { out.push(cur); cur = ch } else cur += ch }
      out.push(cur)
    }
    return out
  }
}

// ---------------------------------------------------------------- loading
const DEFAULT_TYPES: [string, string][] = [['S', 'Shell'], ['FO', 'Interior Finish-Out'], ['CON', 'Consultation'], ['PFO', 'Partial Interior Finish-Out']]

/** bytes of an image given as a data: URL or an http(s) URL; null if it can't be read */
export async function imageBytes(src: string | null | undefined): Promise<Uint8Array | null> {
  if (!src) return null
  try {
    const m = /^data:[^;,]*;base64,(.*)$/s.exec(src)
    if (m) { const bin = atob(m[1]); const out = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i); return out }
    if (/^https?:\/\//.test(src)) { const r = await fetch(src); return r.ok ? new Uint8Array(await r.arrayBuffer()) : null }
  } catch (e) { console.error('agreement image', e) }
  return null
}

/** One file to attach for an agreement: its paper-signed scan as stored, or the agreement drawn as a PDF. */
export async function agreementAttachment(db: SupabaseClient, agreementId: string): Promise<{ filename: string; bytes: Uint8Array } | null> {
  const { data: a, error } = await db.from('agreements')
    .select('id, title, status, doc, published_logo, sent_at, signed_at, signed_copy, paper_signer').eq('id', agreementId).maybeSingle()
  if (error) throw new Error(error.message)
  if (!a || !a.doc?.v || (a.status !== 'sent' && a.status !== 'signed')) return null
  const doc = a.doc as DocState
  const name = fileName(doc.v, a.title ?? '', a.status === 'signed')
  if (a.status === 'signed' && a.signed_copy) {
    const { data: blob, error: dl } = await db.storage.from('agreements').download(a.signed_copy)
    if (dl || !blob) throw new Error(`signed copy: ${dl?.message ?? 'not found'}`)
    const bytes = new Uint8Array(await blob.arrayBuffer())
    if (bytes[0] === 0x25 && bytes[1] === 0x50) return { filename: name + '.pdf', bytes } // %PDF
    // a photo of the signed pages: put it on a Letter page
    const pdf = await PDFDocument.create()
    const im = bytes[0] === 0x89 ? await pdf.embedPng(bytes).catch(() => null) : bytes[0] === 0xff ? await pdf.embedJpg(bytes).catch(() => null) : null
    if (!im) throw new Error('signed copy is not a PDF, PNG or JPEG')
    const pg = pdf.addPage([612, 792]), k = Math.min(576 / im.width, 756 / im.height)
    pg.drawImage(im, { x: (612 - im.width * k) / 2, y: (792 - im.height * k) / 2, width: im.width * k, height: im.height * k })
    return { filename: name + '.pdf', bytes: await pdf.save() }
  }
  let sign: AgreementSign = { initials: {}, initImg: null, sigImg: null, name: '', date: null }
  if (a.status === 'signed') {
    const { data: s } = await db.from('agreement_signatures').select('*').eq('agreement_id', a.id).maybeSingle()
    if (s) sign = {
      initials: s.initials ?? {}, initImg: await imageBytes(s.initials_img), sigImg: await imageBytes(s.signature), name: s.signer_name, title: s.signer_title, date: s.signed_at,
      cert: { email: s.signer_email, signedAt: s.signed_at, ip: s.ip, ua: s.user_agent, hash: s.doc_hash, method: s.method, publishedAt: a.sent_at },
    }
  }
  const { data: fs } = await db.from('firm_settings').select('agreement_types').eq('id', 1).maybeSingle()
  const custom = Array.isArray(fs?.agreement_types) ? (fs!.agreement_types as { code: string; name: string }[]).filter((t) => t && t.code && t.name) : null
  const types: [string, string][] = custom
    ? [...DEFAULT_TYPES.slice(0, 3), ...custom.filter((t) => !['S', 'FO', 'CON'].includes(t.code)).map((t): [string, string] => [t.code, t.name])]
    : DEFAULT_TYPES
  const bytes = await renderAgreementPdf({
    title: a.title ?? 'Agreement', doc, types, sign,
    logo: await imageBytes(doc.v.logo || a.published_logo), archSig: await imageBytes(doc.v.archSig),
  })
  return { filename: name + '.pdf', bytes }
}

/** app/src/lib/printTitle.ts agreementFileName(): "Project Name - 2026-11-11 - Agreement - Signed" */
function fileName(v: Record<string, string>, fallbackTitle: string, signed: boolean) {
  const date = /^\d{4}-\d{2}-\d{2}$/.test(v.date ?? '') ? v.date : new Date().toLocaleDateString('en-CA')
  const ver = (v.version ?? '').trim() || '1'
  const name = (v.projName ?? '').trim() || fallbackTitle.replace(/\s+—\s+(Proposal|Agreement)$/i, '').trim() || 'Agreement'
  return `${name} - ${date} - Agreement - ${signed ? 'Signed' : /^v/i.test(ver) ? ver.toUpperCase() : 'V' + ver}`.replace(/[\\/:*?"<>|]+/g, '-').replace(/\s+/g, ' ')
}
