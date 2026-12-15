// Builds the invoice PDF that rides along with invoice and reminder emails
// (Monograph-style: header, invoice facts, phase table with budget / billed before / remaining / current due).
// Standard Helvetica only, so text is limited to the Windows-1252 character set (see clean()).
import { PDFDocument, StandardFonts, rgb, PDFName, PDFString, type PDFFont, type PDFPage } from 'npm:pdf-lib@1.17.1'
import type { SupabaseClient } from 'npm:@supabase/supabase-js@2'

export type PdfLine = { kind: string; description: string; amount: number; fee?: number | null; prev?: number }
export type PdfData = {
  number: string; issue_date: string | null; due_date: string | null; terms_days: number | null
  period_start: string | null; period_end: string | null; total: number; amount_paid: number; note: string | null
  sched: { label: string; due: string; pct?: number } | null; advance: boolean
  project: { number: string; name: string; address: string | null }
  client: { name: string; address: string | null; attn: string[] }
  lines: PdfLine[]; payLink: string; payWays: string[]
  services?: boolean // template: other items print as a "Services" table with quantity and rate
}

const FIRM = { name: 'Abaya Design & Studio, LLC', lines: ['215 S Denton Tap Rd, Suite 215', 'Coppell, Texas 75019', 'billing@abayadesignstudio.com'] }
const NAVY = rgb(0.008, 0.145, 0.239), INK = rgb(0.11, 0.12, 0.14), MUTED = rgb(0.37, 0.39, 0.41), LINE = rgb(0.89, 0.88, 0.85), BAND = rgb(0.95, 0.95, 0.96)
const W = 612, H = 792, M = 50

// keep to characters standard PDF fonts can draw
const MAP: Record<string, string> = { '→': '->', '←': '<-', '↳': '', '✓': 'v', '×': 'x', '≤': '<=', '≥': '>=', '\u2009': ' ', '\u202f': ' ', '\u00a0': ' ' }
const clean = (s: unknown) => String(s ?? '').replace(/[^\x20-\x7e\u00a0-\u00ff–—‘’“”•…·€]/g, (c) => MAP[c] ?? '')
const money = (n: number) => (Number(n) || 0).toLocaleString('en-US', { style: 'currency', currency: 'USD' })
const date = (iso: string | null) => {
  if (!iso) return '-'
  const [y, m, d] = iso.slice(0, 10).split('-').map(Number)
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' })
}
const termsText = (d: number | null) => (!d ? 'Due on receipt' : `Net ${d}`)
// "CE · Conceptual / Exploratory — Payment 1" -> "Conceptual / Exploratory"
const phaseName = (d: string) => d.replace(/^[A-Z]{2,3}\s*·\s*/, '').replace(/\s+—\s+.*$/, '')

export async function renderInvoicePdf(d: PdfData, logo?: Uint8Array | null): Promise<Uint8Array> {
  const doc = await PDFDocument.create()
  doc.setTitle(`Invoice ${d.number}`); doc.setAuthor(FIRM.name); doc.setCreator('Abaya Design Studio')
  const font = await doc.embedFont(StandardFonts.Helvetica), bold = await doc.embedFont(StandardFonts.HelveticaBold)
  const img = logo ? await doc.embedPng(logo).catch(() => null) : null
  let page = doc.addPage([W, H]); let y = H - M

  const text = (s: string, x: number, yy: number, o: { f?: PDFFont; size?: number; color?: ReturnType<typeof rgb>; right?: boolean; center?: boolean; p?: PDFPage } = {}) => {
    const f = o.f ?? font, size = o.size ?? 10, t = clean(s), w = f.widthOfTextAtSize(t, size)
    ;(o.p ?? page).drawText(t, { x: o.right ? x - w : o.center ? x - w / 2 : x, y: yy, size, font: f, color: o.color ?? INK })
  }
  const wrap = (s: string, width: number, f: PDFFont = font, size = 10) => {
    const out: string[] = []
    for (const para of String(s ?? '').split(/\r?\n/).map(clean)) { // split first: clean() drops line breaks
      let cur = ''
      for (const word of para.split(/\s+/)) {
        const t = cur ? cur + ' ' + word : word
        if (f.widthOfTextAtSize(t, size) <= width || !cur) cur = t; else { out.push(cur); cur = word }
      }
      out.push(cur)
    }
    return out
  }
  const rule = (yy: number, x1 = M, x2 = W - M, c = LINE) => page.drawLine({ start: { x: x1, y: yy }, end: { x: x2, y: yy }, thickness: 0.75, color: c })
  const need = (h: number) => { if (y - h < M + 30) { page = doc.addPage([W, H]); y = H - M } }

  // ---- header: logo, bill from, bill to
  const top = y
  if (img) page.drawImage(img, { x: M, y: top - 84, width: 84, height: 84 })
  else {
    page.drawRectangle({ x: M, y: top - 84, width: 84, height: 84, color: NAVY })
    text('ABAYA', M + 42, top - 44, { f: bold, size: 16, color: rgb(0.93, 0.9, 0.84), center: true })
  }
  const col2 = 230, col3 = 420
  text('Bill from', col2, top - 8, { color: MUTED, size: 9 })
  text(FIRM.name, col2, top - 24, { f: bold })
  FIRM.lines.forEach((l, i) => text(l, col2, top - 38 - i * 13, { size: 9.5 }))
  text('Bill to', col3, top - 8, { color: MUTED, size: 9 })
  let by = top - 24
  for (const l of wrap(d.client.name, W - M - col3, bold)) { text(l, col3, by, { f: bold }); by -= 13 }
  for (const l of (d.client.address ? wrap(d.client.address, W - M - col3, font, 9.5) : [])) { text(l, col3, by, { size: 9.5 }); by -= 13 }
  if (d.client.attn.length) for (const l of wrap('Attn: ' + d.client.attn.join(', '), W - M - col3, font, 9.5)) { text(l, col3, by, { size: 9.5, color: MUTED }); by -= 13 }
  y = Math.min(top - 100, by - 8)

  // ---- project / period / payment
  text('Project', M, y, { color: MUTED, size: 9 })
  const tagW = bold.widthOfTextAtSize(clean(d.project.number), 8.5) + 10
  page.drawRectangle({ x: M, y: y - 21, width: tagW, height: 14, color: NAVY })
  text(d.project.number, M + 5, y - 17, { f: bold, size: 8.5, color: rgb(1, 1, 1) })
  const nameLines = wrap(d.project.name, col2 - M - tagW - 16, bold)
  nameLines.forEach((l, i) => text(l, M + tagW + 6, y - 17 - i * 13, { f: bold }))
  let py = y - 17 - nameLines.length * 13
  if (d.project.address) for (const l of wrap(d.project.address, col2 - M - 10, font, 9)) { text(l, M, py - 2, { size: 9, color: MUTED }); py -= 12 }
  const period = d.period_start && d.period_end ? `${date(d.period_start)} - ${date(d.period_end)}` : d.period_end ? date(d.period_end) : ''
  if (period) { text('Services through', col2, y, { color: MUTED, size: 9 }); text(period, col2, y - 17, { f: bold }) }
  if (d.sched) {
    text(d.sched.label, col3, y, { color: MUTED, size: 9 })
    wrap([d.sched.due, d.sched.pct ? `${d.sched.pct}% of the fee` : ''].filter(Boolean).join(' · ') || 'Per the agreement', W - M - col3, bold).forEach((l, i) => text(l, col3, y - 17 - i * 13, { f: bold }))
  } else if (d.advance) { text('Billing', col3, y, { color: MUTED, size: 9 }); text('Down payment, in advance', col3, y - 17, { f: bold }) }
  y = Math.min(py, y - 30) - 16

  if (d.note?.trim()) {
    text('Note', M, y, { color: MUTED, size: 9 }); y -= 15
    for (const l of wrap(d.note, W - 2 * M)) { need(14); text(l, M, y); y -= 13 }
    y -= 8
  }

  // ---- invoice facts
  const facts: [string, string][] = [['Invoice #', d.number], ['Terms', termsText(d.terms_days)], ['Issue date', date(d.issue_date)], ['Due date', date(d.due_date)], ['Invoice total', money(d.total)]]
  const cw = (W - 2 * M) / facts.length
  page.drawRectangle({ x: M, y: y - 44, width: W - 2 * M, height: 44, borderColor: LINE, borderWidth: 0.75 })
  page.drawRectangle({ x: M, y: y - 20, width: W - 2 * M, height: 20, color: BAND })
  facts.forEach(([k, v], i) => { const cx = M + cw * i + cw / 2; text(k, cx, y - 14, { size: 9, color: MUTED, center: true }); text(v, cx, y - 36, { f: bold, center: true }) })
  y -= 70

  // ---- architecture services (phase lines)
  const phases = d.lines.filter((l) => l.kind === 'phase')
  if (phases.length) {
    need(90)
    text(d.sched ? `Architecture Services — ${d.sched.label}` : 'Architecture Services', M, y, { f: bold, size: 13 }); y -= 22
    const cols = [{ k: 'Phase', x: M + 6 }, { k: 'Budget', x: 270, r: true }, { k: 'Prev. billed ($)', x: 350, r: true }, { k: 'Prev. billed (%)', x: 420, r: true }, { k: 'Remaining ($)', x: 490, r: true }, { k: 'Current due', x: W - M - 4, r: true }]
    const head = () => { cols.forEach((c) => text(c.k.toUpperCase(), c.x, y, { size: 7.5, color: MUTED, right: c.r })); y -= 8; rule(y); y -= 16 }
    head()
    let tf = 0, tp = 0, tr = 0, tc = 0
    for (const l of phases) {
      const fee = Number(l.fee) || 0, prev = Number(l.prev) || 0, rem = fee - prev
      tf += fee; tp += prev; tr += rem; tc += l.amount
      const name = wrap(phaseName(l.description), 270 - 70 - M, font, 9.5)
      need(14 * name.length + 10); if (y > H - M - 5) head()
      name.forEach((n, i) => text(n, cols[0].x, y - i * 12, { size: 9.5 }))
      text(fee ? money(fee) : '-', cols[1].x, y, { size: 9.5, right: true })
      text(money(prev), cols[2].x, y, { size: 9.5, right: true })
      text(fee ? `${Math.round(prev / fee * 100)}%` : '-', cols[3].x, y, { size: 9.5, right: true })
      text(fee ? money(rem) : '-', cols[4].x, y, { size: 9.5, right: true })
      text(money(l.amount), cols[5].x, y, { size: 9.5, right: true })
      y -= 12 * (name.length - 1) + 8; rule(y); y -= 15
    }
    need(30)
    page.drawRectangle({ x: M, y: y - 9, width: W - 2 * M, height: 24, color: BAND })
    text('Architecture Services Total', cols[0].x, y, { f: bold, size: 9.5 })
    text(money(tf), cols[1].x, y, { f: bold, size: 9.5, right: true }); text(money(tp), cols[2].x, y, { f: bold, size: 9.5, right: true })
    text(tf ? `${Math.round(tp / tf * 100)}%` : '-', cols[3].x, y, { f: bold, size: 9.5, right: true }); text(money(tr), cols[4].x, y, { f: bold, size: 9.5, right: true })
    text(money(tc), cols[5].x, y, { f: bold, size: 9.5, right: true })
    y -= 36
  }

  // ---- other sections: description + amount
  const section = (title: string, ls: PdfLine[]) => {
    if (!ls.length) return
    need(60); text(title, M, y, { f: bold, size: 13 }); y -= 22
    text('DESCRIPTION', M + 6, y, { size: 7.5, color: MUTED }); text('AMOUNT', W - M - 4, y, { size: 7.5, color: MUTED, right: true }); y -= 8; rule(y); y -= 16
    for (const l of ls) {
      const desc = wrap(l.description, W - 2 * M - 120, font, 9.5)
      need(12 * desc.length + 12)
      desc.forEach((t, i) => text(t, M + 6, y - i * 12, { size: 9.5 }))
      text(money(l.amount), W - M - 4, y, { size: 9.5, right: true })
      y -= 12 * (desc.length - 1) + 8; rule(y); y -= 15
    }
    const sum = ls.reduce((a, l) => a + l.amount, 0)
    text(`${title} total`, W - M - 110, y, { f: bold, size: 9.5, right: true }); text(money(sum), W - M - 4, y, { f: bold, size: 9.5, right: true }); y -= 30
  }
  section('Hourly Services', d.lines.filter((l) => l.kind === 'hourly'))
  section('Reimbursable Expenses', d.lines.filter((l) => l.kind === 'expense' || l.kind === 'markup'))
  const others = d.lines.filter((l) => !['phase', 'hourly', 'expense', 'markup'].includes(l.kind))
  if (d.services && others.length) { // "Services": description, quantity, rate, current due, then a total band
    const qx = W - M - 190, rx = W - M - 100
    need(70); text('Services', M, y, { f: bold, size: 13 }); y -= 22
    text('DESCRIPTION', M + 6, y, { size: 7.5, color: MUTED }); text('QUANTITY', qx, y, { size: 7.5, color: MUTED, right: true }); text('RATE', rx, y, { size: 7.5, color: MUTED, right: true }); text('CURRENT DUE', W - M - 4, y, { size: 7.5, color: MUTED, right: true }); y -= 8; rule(y); y -= 16
    for (const l of others) {
      const desc = wrap(l.description, qx - M - 50, font, 9.5)
      need(12 * desc.length + 12)
      desc.forEach((t, i) => text(t, M + 6, y - i * 12, { size: 9.5 }))
      text('1', qx, y, { size: 9.5, right: true }); text(money(l.amount), rx, y, { size: 9.5, right: true }); text(money(l.amount), W - M - 4, y, { size: 9.5, right: true })
      y -= 12 * (desc.length - 1) + 8; rule(y); y -= 15
    }
    need(30)
    page.drawRectangle({ x: M, y: y - 9, width: W - 2 * M, height: 24, color: BAND })
    text('Total Services', M + 6, y, { f: bold, size: 9.5 }); text(money(others.reduce((a, l) => a + l.amount, 0)), W - M - 4, y, { f: bold, size: 9.5, right: true })
    y -= 36
  } else section('Other Items', others)

  // ---- totals
  need(80)
  const tx = W - M - 230
  const tot = (k: string, v: string, b = false) => { text(k, tx, y, { f: b ? bold : font, size: b ? 12 : 10 }); text(v, W - M, y, { f: b ? bold : font, size: b ? 12 : 10, right: true }); y -= 8; rule(y, tx); y -= 18 }
  if (d.services) tot('Subtotal', money(d.total))
  tot('Invoice total', money(d.total), !(d.amount_paid > 0))
  if (d.amount_paid > 0) { tot('Payments received', '-' + money(d.amount_paid)); tot('Balance due', money(Math.max(0, d.total - d.amount_paid)), true) }
  y -= 14

  // ---- how to pay
  need(80)
  const ways = d.payWays.length ? `Pay online by ${d.payWays.join(', ').replace(/, ([^,]*)$/, ' or $1')} from your invoice page.` : 'View this invoice online.'
  for (const l of wrap(`Thank you for your business! ${ways}`, W - 2 * M)) { text(l, M, y); y -= 13 }
  y -= 4
  if (d.payLink) {
    const label = 'View and pay invoice online', lw = bold.widthOfTextAtSize(label, 11)
    text(label, M, y, { f: bold, size: 11, color: rgb(0.2, 0.3, 0.75) })
    page.drawLine({ start: { x: M, y: y - 2 }, end: { x: M + lw, y: y - 2 }, thickness: 0.6, color: rgb(0.2, 0.3, 0.75) })
    const annot = doc.context.obj({ Type: 'Annot', Subtype: 'Link', Rect: [M, y - 4, M + lw, y + 12], Border: [0, 0, 0],
      A: { Type: 'Action', S: 'URI', URI: PDFString.of(d.payLink) } })
    page.node.set(PDFName.of('Annots'), doc.context.obj([...(page.node.Annots()?.asArray() ?? []), doc.context.register(annot)]))
    y -= 20
  }
  for (const l of wrap(`Checks payable to ${FIRM.name}, with the invoice number in the memo, mailed to ${FIRM.lines[0]}, ${FIRM.lines[1]}.`, W - 2 * M, font, 9)) { text(l, M, y, { size: 9, color: MUTED }); y -= 12 }

  // ---- footer on every page
  const pages = doc.getPages()
  pages.forEach((p, i) => {
    text(`${FIRM.name}  ·  Invoice ${d.number}`, M, 28, { size: 8, color: MUTED, p })
    text(`Page ${i + 1} of ${pages.length}`, W - M, 28, { size: 8, color: MUTED, right: true, p })
  })
  return await doc.save()
}

/** Everything the PDF shows, read with the service role. payLink is the recipient's own tracked link. */
export async function loadInvoicePdfData(db: SupabaseClient, invoiceId: string, payLink: string): Promise<PdfData> {
  const { data: inv, error } = await db.from('invoices')
    .select('id, number, issue_date, due_date, terms_days, period_start, period_end, total, amount_paid, note, billing_basis, template_opts, allow_ach, allow_card, allow_wire, allow_zelle, client_id, projects(number, name, address), clients(name, address)')
    .eq('id', invoiceId).single()
  if (error || !inv) throw new Error(error?.message ?? 'Invoice not found')
  const { data: lines } = await db.from('invoice_lines').select('kind, phase_id, description, amount, sort').eq('invoice_id', invoiceId).order('sort')
  const phaseIds = [...new Set((lines ?? []).filter((l) => l.kind === 'phase' && l.phase_id).map((l) => l.phase_id as string))]
  const fees: Record<string, number> = {}, prev: Record<string, number> = {}
  if (phaseIds.length) {
    const { data: ph } = await db.from('phases').select('id, fee').in('id', phaseIds)
    for (const x of ph ?? []) fees[x.id] = Number(x.fee) || 0
    const { data: older } = await db.from('invoice_lines').select('phase_id, amount, invoice_id, invoices!inner(status, issue_date)').in('phase_id', phaseIds).in('kind', ['phase', 'hourly']).neq('invoice_id', invoiceId)
    // deno-lint-ignore no-explicit-any
    for (const l of (older ?? []) as any[]) if (['open', 'paid'].includes(l.invoices?.status) && (!inv.issue_date || (l.invoices?.issue_date ?? '') <= inv.issue_date)) prev[l.phase_id] = (prev[l.phase_id] ?? 0) + Number(l.amount)
  }
  // "Attn:" the people it's addressed to, by name where the client's contacts list them
  const { data: rc } = await db.from('invoice_recipients').select('email, kind').eq('invoice_id', invoiceId).eq('kind', 'to')
  const { data: cc } = inv.client_id ? await db.from('client_contacts').select('name, email').eq('client_id', inv.client_id) : { data: [] }
  const attn = (rc ?? []).map((r) => (cc ?? []).find((x) => x.email?.toLowerCase() === r.email.toLowerCase())?.name).filter((x): x is string => !!x && !!x.trim())
  let sched: PdfData['sched'] = null
  if (inv.billing_basis?.startsWith('schedule:')) { try { const j = JSON.parse(inv.billing_basis.slice(9)); sched = { label: String(j.label ?? 'Payment'), due: String(j.due ?? ''), pct: Number(j.pct) || undefined } } catch { sched = { label: 'Payment', due: '' } } }
  const online = !!Deno.env.get('STRIPE_SECRET_KEY')
  const { data: fs } = await db.from('firm_settings').select('wire_routing, wire_account, zelle_email, zelle_phone').eq('id', 1).maybeSingle()
  const payWays = [online && inv.allow_ach && 'bank (ACH)', online && inv.allow_card && 'card', inv.allow_wire && fs?.wire_routing && fs?.wire_account && 'wire', inv.allow_zelle && (fs?.zelle_email || fs?.zelle_phone) && 'Zelle'].filter(Boolean) as string[]
  // deno-lint-ignore no-explicit-any
  const p = inv.projects as any, c = inv.clients as any
  return {
    number: inv.number, issue_date: inv.issue_date, due_date: inv.due_date, terms_days: inv.terms_days, period_start: inv.period_start, period_end: inv.period_end,
    total: Number(inv.total), amount_paid: Number(inv.amount_paid), note: inv.note, sched, advance: inv.billing_basis === 'advance',
    // deno-lint-ignore no-explicit-any
    services: !!(inv.template_opts as any)?.services,
    project: { number: p?.number ?? '', name: p?.name ?? '', address: p?.address ?? null },
    client: { name: c?.name ?? '', address: c?.address ?? null, attn: [...new Set(attn)] },
    lines: (lines ?? []).map((l) => ({ kind: l.kind, description: l.description ?? '', amount: Number(l.amount),
      ...(l.kind === 'phase' && l.phase_id ? { fee: fees[l.phase_id] ?? null, prev: Math.round((prev[l.phase_id] ?? 0) * 100) / 100 } : {}) })),
    payLink, payWays,
  }
}

/** The firm logo for the PDF, from the public site (falls back to a drawn mark). */
export async function fetchLogo(baseUrl: string): Promise<Uint8Array | null> {
  try { const r = await fetch(`${baseUrl}/invoice-logo.png`); return r.ok ? new Uint8Array(await r.arrayBuffer()) : null } catch { return null }
}

export function toBase64(bytes: Uint8Array) {
  let s = ''
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000))
  return btoa(s)
}
