/** What a signed agreement says, as data: payment schedule, per-phase meetings/revisions/deliverables, exclusions. */
export type PayRow = { label?: string; due?: string; pct?: string | number; phase?: string; phases?: string[] }
export type PhDoc = { on?: boolean; meet?: string | number; rev?: string | number; deliv?: string; scope?: string }
export type Glance = { id: string; title: string; total_fee: number | null; signed_at: string | null; pay: PayRow[] | null; ph: Record<string, PhDoc> | null; ex: { t: string; on: boolean }[] | null }
export const GLANCE_SELECT = 'id, title, total_fee, signed_at, pay:doc->pay, ph:doc->ph, ex:doc->ex'

export const ORDER = ['CE', 'SD', 'DD', 'CD', 'BN', 'PM', 'CA']
const num = (v: unknown) => Number(String(v ?? '').replace(/[^0-9.]/g, '')) || 0

/** Phase codes a payment row covers, from its free-text phase list ("Schematic Design, 1/2 Construction Documentation"). */
export function payCodes(text: string | undefined): string[] {
  const out: string[] = []
  for (const part of String(text ?? '').split(/[,;&+]|\band\b/i)) {
    const s = part.toLowerCase()
    const c = /concept|explorat/.test(s) ? 'CE' : /schematic/.test(s) ? 'SD' : /development/.test(s) ? 'DD'
      : /construction\s*doc/.test(s) ? 'CD' : /bid/.test(s) ? 'BN' : /permit/.test(s) ? 'PM' : /construction\s*admin|\bca\b/.test(s) ? 'CA'
      : (/^\s*(ce|sd|dd|cd|bn|pm|ca)\s*$/i.exec(s)?.[1] ?? '').toUpperCase()
    if (c && !out.includes(c)) out.push(c)
  }
  return out
}
export function payments(g: Glance) {
  const fee = Number(g.total_fee) || 0
  let cum = 0
  return (Array.isArray(g.pay) ? g.pay : []).map((p, i) => {
    const pct = num(p.pct), amount = Math.round(fee * pct) / 100
    cum += amount
    return { i, label: p.label?.trim() || `Payment ${i + 1}`, due: p.due?.trim() ?? '', phaseText: p.phase?.trim() ?? '', codes: Array.isArray(p.phases) && p.phases.length ? p.phases.filter((c) => ORDER.includes(c)) : payCodes(p.phase), pct, amount, through: Math.round(cum * 100) / 100 }
  })
}
export function phaseTerms(g: Glance) {
  const ph = g.ph && typeof g.ph === 'object' ? g.ph : {}
  return ORDER.filter((k) => ph[k]?.on).map((k) => ({
    code: k, meet: num(ph[k].meet), rev: num(ph[k].rev),
    deliv: String(ph[k].deliv ?? '').split('\n').map((x) => x.trim()).filter(Boolean),
  }))
}
export const excluded = (g: Glance) => (Array.isArray(g.ex) ? g.ex : []).filter((x) => x.on && x.t?.trim()).map((x) => x.t.trim())
