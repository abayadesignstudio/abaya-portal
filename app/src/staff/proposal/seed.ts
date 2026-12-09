// Default proposal layout, filled from an agreement draft.
// A proposal is fixed US Letter pages (816 × 1056 px at 96 px/in) of freely positioned blocks.
// Blocks with `bind` were filled from the agreement; "Refresh from agreement" refills them (their position stays).
import { numberedPhases, type DocState } from '../../lib/agreementTemplate'

export const PAGE_W = 816
export const PAGE_H = 1056
export const MARGIN = 48
export const GRID = 8

export type BlockKind = 'text' | 'image' | 'box'
export type Block = {
  id: string; kind: BlockKind; x: number; y: number; w: number; h: number; z: number
  /** text: rich HTML, edited in place */
  html?: string
  /** image: 'asset:crest' (built in) or a storage path in proposal-media */
  src?: string
  /** box: fill and border */
  fill?: string; border?: string; borderW?: number
  /** text: text grows to fit, h is its minimum height */
  locked?: boolean
  bind?: string
}
export type Page = { id: string; blocks: Block[] }

export const NAVY = '#02253d'
export const INK = '#2b2f38'
export const MUTED = '#5d6470'
export const GOLD = '#8a6d3b'
export const PARCHMENT = '#f2ead6'
export const IVORY = '#fbf9f4'
const GAR = "'EB Garamond', Garamond, serif"
const LATO = 'Lato, Arial, sans-serif'

export const uid = () => Math.random().toString(36).slice(2, 10)
const esc = (s: unknown) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]!))

const W = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve']
const words = (n: number) => (n <= 12 ? `${W[n]} (${n})` : String(n))
const num = (v: unknown) => Number(String(v ?? '').replace(/[^0-9.]/g, '')) || 0
const money = (n: number, cents = false) => '$' + n.toLocaleString('en-US', { minimumFractionDigits: cents ? 2 : 0, maximumFractionDigits: cents ? 2 : 0 })
const longDate = (iso: string) => { const d = iso ? new Date(iso + 'T12:00:00') : new Date(); return d.toLocaleDateString('en-US', { month: 'long', day: 'numeric', year: 'numeric' }) }

/** The figures a proposal shows, read from an agreement draft. */
export function figures(doc: DocState) {
  const v = doc.v
  const total = num(v.fee)
  const cons = (doc.cfee?.items ?? []).map((c) => ({ label: c.label, amount: num(c.amount) })).filter((c) => c.amount > 0)
  const consTotal = cons.reduce((a, c) => a + c.amount, 0)
  const phases = numberedPhases(doc).filter((r) => r.shown && r.p.on).map((r) => {
    const pct = num(doc.split?.[r.key])
    const meet = num(r.p.meet), rev = num(r.p.rev)
    const scope = String(r.p.scope ?? '').split('\n').map((s) => s.trim()).filter(Boolean)
      .map((s) => s.replace(/\[meetings\]/g, words(meet)).replace(/\[revisions\]/g, words(rev)))
    const deliv = String(r.p.deliv ?? '').split('\n').map((s) => s.trim()).filter(Boolean)
    return { key: r.key, label: r.label, name: r.name, ab: r.ab, pct, fee: Math.round(total * pct) / 100, meet, rev, scope, deliv, note: String(r.p.note ?? '').trim() }
  })
  const pay = (doc.pay ?? []).map((p) => ({ label: p.label, due: p.due, phase: p.phase, pct: num(p.pct), amount: Math.round(total * num(p.pct)) / 100 }))
  const ex = (doc.ex ?? []).filter((e) => e.on && e.t.trim()).map((e) => e.t.trim())
  const rates = [['Principal', v.rP], ['Project Architect', v.rPA], ['Designer', v.rD]].filter(([, r]) => num(r) > 0).map(([n, r]) => `${n} ${money(num(r))}/hr`)
  return { v, total, cons, consTotal, arch: total - consTotal, phases, pay, ex, rates }
}

const label = (t: string) => `<p style="margin:0;font-family:${LATO};font-weight:700;font-size:9pt;letter-spacing:.3em;text-transform:uppercase;color:${NAVY};text-align:center">${esc(t)}</p>`
const h = (t: string, size = 15) => `<p style="margin:0 0 6px;font-family:${GAR};font-weight:700;font-size:${size}pt;color:${NAVY}">${esc(t)}</p>`
const small = (t: string) => `<p style="margin:0 0 6px;font-family:${LATO};font-size:8.5pt;line-height:1.45;color:${MUTED}">${t}</p>`

/** HTML for each bound block, from the agreement. */
export function boundHtml(doc: DocState, project: { number?: string; name?: string } | null): Record<string, string> {
  const f = figures(doc), v = f.v
  const owner = esc(v.ownerName || 'the Owner')
  const program = String(v.progIntro ?? '').split('\n').map((s) => s.replace(/^[-•]\s*/, '').trim()).filter(Boolean)
  const tr = (cells: string[], bold = false) => `<tr>${cells.map((c, i) => `<td style="padding:4px 6px;border-bottom:1px solid #d3d7d7;${i ? 'text-align:right;white-space:nowrap;' : ''}${bold ? 'font-weight:700;border-top:1px solid ' + NAVY + ';' : ''}">${c}</td>`).join('')}</tr>`
  const table = (head: string[], rows: string) => `<table style="width:100%;border-collapse:collapse;font-family:${LATO};font-size:9pt;color:${INK}"><tr>${head.map((c, i) => `<th style="padding:4px 6px;border-bottom:1px solid ${NAVY};font-size:7pt;letter-spacing:.12em;text-transform:uppercase;color:${MUTED};text-align:${i ? 'right' : 'left'}">${c}</th>`).join('')}</tr>${rows}</table>`
  const phaseCard = (p: ReturnType<typeof figures>['phases'][number]) => `
<div style="border:1px solid #d3d7d7;margin:0 0 8px;background:#ffffff">
<div style="display:flex;justify-content:space-between;padding:5px 10px;background:#eef1f3;font-family:${GAR};font-weight:700;font-size:12pt;color:${NAVY}"><span>${esc(p.label)} ${esc(p.name)}</span><span>${money(p.fee)}</span></div>
<div style="display:grid;grid-template-columns:1.3fr 1fr">
<ul style="margin:0;padding:6px 10px 6px 24px;font-family:${LATO};font-size:8.6pt;line-height:1.35;color:${INK}">${p.scope.map((s) => `<li>${esc(s)}</li>`).join('')}</ul>
<div style="padding:6px 10px;border-left:1px solid #d3d7d7;font-family:${LATO};font-size:8.6pt;line-height:1.35;color:${INK}">
<p style="margin:0"><b>${p.meet}</b> ${p.key === 'CA' ? 'site visits' : 'meetings'} · <b>${p.rev}</b> revision rounds</p>
<p style="margin:4px 0 0;color:${MUTED};font-size:7.8pt"><b style="color:${INK}">Deliverables (${p.deliv.length}):</b> ${esc(p.deliv.join(' · '))}</p></div></div></div>`

  return {
    'cover.kicker': label('Proposal for Architectural Services'),
    'cover.title': `<p style="margin:0;font-family:${GAR};font-weight:700;font-size:44pt;line-height:1.06;color:${NAVY};text-align:center">${esc(v.projName || project?.name || 'Project name')}</p>`,
    'cover.address': `<p style="margin:0;font-family:${GAR};font-style:italic;font-weight:600;font-size:14pt;color:${NAVY};text-align:center">${esc(v.projAddr || 'Project address')}</p>`,
    'cover.for': `<p style="margin:0;font-family:${GAR};font-style:italic;font-weight:600;font-size:12.5pt;line-height:1.4;color:${NAVY};text-align:center">Prepared for ${owner}<br>${esc(longDate(v.date))}</p>`,
    'cover.firm': label('Abaya Design Studio'),
    letter: `${label('Re: Enclosed proposal').replace('text-align:center', 'text-align:left')}
<p style="margin:10px 0 8px;font-family:${GAR};font-size:12pt;line-height:1.45;color:${INK}">Dear ${owner},</p>
<p style="margin:0 0 8px;font-family:${GAR};font-size:12pt;line-height:1.45;color:${INK}">Thank you for the opportunity to propose on ${esc(v.projName || 'your project')}. We propose ${words(f.phases.length).split(' ')[0]} phases of service for a fixed fee of ${money(f.total)}${f.consTotal ? ', engineering included' : ''}. The pages that follow set out what we will design, whom we will meet with on your behalf, what each phase includes, and what it costs. Please send any questions or changes, however small; we will revise the proposal before issuing the Agreement.</p>
<p style="margin:0;font-family:${GAR};font-style:italic;font-size:12pt;color:${NAVY}">${esc(v.signer || 'Joshua Abaya, Architect')}</p>`,
    brief: `${h('The brief')}<ul style="margin:0;padding-left:18px;font-family:${GAR};font-size:11.5pt;line-height:1.4;color:${INK}">${(program.length ? program : ['Describe the project here.']).map((s) => `<li>${esc(s)}</li>`).join('')}</ul>`,
    approach: `${h('Our approach')}<p style="margin:0;font-family:${GAR};font-size:11.5pt;line-height:1.45;color:${INK}">Describe how you will approach the design and the approvals.</p>`,
    milestones: `${h('Project milestones')}<ol style="margin:0;padding-left:20px;font-family:${LATO};font-size:9.5pt;line-height:1.5;color:${INK}"><li><b>Agreement signed</b></li>${f.phases.map((p) => `<li><b>${esc(p.name)}</b> complete</li>`).join('')}</ol>
${small(f.pay.map((p) => `<b>${esc(p.label)}</b>: ${esc(p.due)}`).join('<br>'))}`,
    'scope.title': h('Scope of services', 18),
    ...Object.fromEntries(f.phases.map((p) => ['phase:' + p.key, phaseCard(p)])),
    pricing: `${h(`A fixed fee of ${money(f.total)}`, 18)}
${table(['Phase', 'Share', 'Fee'], f.phases.map((p) => tr([esc(p.name), p.pct + '%', money(p.fee)])).join('') + tr(['Total', '100%', money(f.total)], true))}
${f.consTotal ? small(`Includes engineering of ${money(f.consTotal)}: ${f.cons.map((c) => `${esc(c.label)} ${money(c.amount)}`).join(' · ')}. Architecture ${money(f.arch)}.`) : ''}
<div style="height:10px"></div>${h('Payment terms', 13)}
${table(['Payment', 'Share', 'Amount'], f.pay.map((p) => tr([`<b>${esc(p.label)}</b> · ${esc(p.due)}<br><span style="color:${MUTED};font-size:8pt">${esc(p.phase)}</span>`, p.pct + '%', money(p.amount, true)])).join(''))}`,
    terms: `${h('Beyond the stated limits', 13)}${small(`Services beyond the meetings, review rounds and site visits stated are additional services, performed only with your written approval, at ${esc(f.rates.join(' · ') || 'our hourly rates')}.`)}
${h('Not included', 13)}${small(esc(f.ex.join('; ')) || 'List exclusions here.')}`,
    contact: `${h('Contact', 13)}${small('215 S Denton Tap Road, Suite 215, Coppell, Texas 75019<br>(214) 606-0951 · joshua@abayadesignstudio.com · abayadesignstudio.com')}`,
    next: `<p style="margin:0;font-family:${GAR};font-size:11.5pt;line-height:1.45;color:#f4efe4"><b style="color:#d8c08a">Next step.</b> On your acceptance we issue the Owner–Architect Agreement, which carries these terms with our standard conditions and supersedes this proposal. Work begins once the Agreement is signed and the first payment is received.</p>`,
    header: `<p style="margin:0;font-family:${LATO};font-weight:700;font-size:7.5pt;letter-spacing:.24em;text-transform:uppercase;color:${NAVY}">Abaya Design Studio${project?.number ? ' · ' + esc(project.number) : ''}</p>`,
  }
}

const T = (bind: string, x: number, y: number, w: number, h = 24, z = 5): Block => ({ id: uid(), kind: 'text', x, y, w, h, z, bind })
const header = (): Block[] => [
  { id: uid(), kind: 'image', x: MARGIN, y: 32, w: 28, h: 28, z: 5, src: 'asset:crest' },
  T('header', MARGIN + 38, 40, 400, 16),
  { id: uid(), kind: 'box', x: MARGIN, y: 68, w: PAGE_W - 2 * MARGIN, h: 1, z: 4, fill: '#c9ced3' },
]

/** The standard four-page layout, filled from the agreement. */
export function seedPages(doc: DocState, project: { number?: string; name?: string } | null): Page[] {
  const cw = PAGE_W - 2 * MARGIN
  const pages: Page[] = [
    { id: uid(), blocks: [
      { id: uid(), kind: 'image', x: 0, y: 0, w: PAGE_W, h: PAGE_H, z: 1, fill: PARCHMENT },
      { id: uid(), kind: 'box', x: 40, y: 40, w: PAGE_W - 80, h: PAGE_H - 80, z: 2, border: NAVY, borderW: 4 },
      T('cover.kicker', 96, 144, PAGE_W - 192), T('cover.title', 80, 184, PAGE_W - 160, 120), T('cover.address', 96, 336, PAGE_W - 192),
      T('cover.for', 96, 808, PAGE_W - 192, 48),
      { id: uid(), kind: 'image', x: PAGE_W / 2 - 44, y: 872, w: 88, h: 88, z: 5, src: 'asset:crest' },
      T('cover.firm', 96, 976, PAGE_W - 192),
    ] },
    { id: uid(), blocks: [...header(),
      { ...T('letter', MARGIN, 88, cw, 200), fill: '#ffffff', border: '#d3d7d7', borderW: 1 },
      T('brief', MARGIN, 336, cw / 2 - 12, 240), T('approach', MARGIN, 600, cw / 2 - 12, 160), T('milestones', MARGIN + cw / 2 + 12, 336, cw / 2 - 12, 420)] },
    ...scopePages(doc, cw),
    { id: uid(), blocks: [...header(), T('pricing', MARGIN, 88, cw, 420), T('terms', MARGIN, 560, cw / 2 - 12, 220), T('contact', MARGIN + cw / 2 + 12, 560, cw / 2 - 12, 120),
      { ...T('next', MARGIN, 900, cw, 60), fill: NAVY }] },
  ]
  return fill(pages, doc, project)
}

/** One block per phase, packed onto as many pages as they need (estimated; "Tidy" fixes any overlap). */
function scopePages(doc: DocState, cw: number): Page[] {
  const ph = figures(doc).phases
  const est = (p: (typeof ph)[number]) => 40 + Math.max(p.scope.reduce((a, s) => a + Math.ceil(s.length / 62), 0) * 15, 30 + Math.ceil(p.deliv.join(' · ').length / 55) * 13) + 20
  const out: Page[] = []
  let cur: Page | null = null, y = 0
  ph.forEach((p) => {
    const hgt = est(p)
    if (!cur || y + hgt > PAGE_H - MARGIN) {
      cur = { id: uid(), blocks: header() }; out.push(cur); y = 88
      if (out.length === 1) { cur.blocks.push(T('scope.title', MARGIN, y, cw, 32)); y += 44 }
    }
    cur.blocks.push(T('phase:' + p.key, MARGIN, y, cw, hgt - 12)); y += hgt
  })
  return out.length ? out : [{ id: uid(), blocks: [...header(), T('scope.title', MARGIN, 88, cw, 32)] }]
}

/** Refill every bound block from the agreement, keeping positions. */
export function fill(pages: Page[], doc: DocState, project: { number?: string; name?: string } | null): Page[] {
  const html = boundHtml(doc, project)
  return pages.map((pg) => ({ ...pg, blocks: pg.blocks.map((b) => (b.bind && html[b.bind] != null ? { ...b, html: html[b.bind] } : b)) }))
}
