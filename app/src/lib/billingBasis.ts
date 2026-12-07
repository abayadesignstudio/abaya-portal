/** invoices.billing_basis: 'progress' (work done), 'advance' (down payment ahead of the work), or an agreement payment,
 *  stored as 'schedule:' + JSON { label, due, pct } so the invoice can quote the agreement's own wording. */
export type Basis = { kind: 'progress' | 'advance' | 'schedule'; label?: string; due?: string; pct?: number }
export function parseBasis(b: string | null | undefined): Basis {
  if (b === 'advance') return { kind: 'advance' }
  if (b?.startsWith('schedule:')) { try { const j = JSON.parse(b.slice(9)); return { kind: 'schedule', label: String(j.label ?? 'Payment'), due: String(j.due ?? ''), pct: Number(j.pct) || undefined } } catch { return { kind: 'schedule', label: 'Payment' } } }
  return { kind: 'progress' }
}
export const scheduleBasis = (label: string, due: string, pct: number) => 'schedule:' + JSON.stringify({ label, due, pct })
/** Footnote for an agreement payment: the agreement's own words. */
export const schedNote = (b: Basis) => `${b.label ?? 'This payment'} under the Owner–Architect Agreement${b.due ? `: ${b.due.charAt(0).toLowerCase() + b.due.slice(1)}` : ''}${b.pct ? ` (${b.pct}% of the fee)` : ''}. It is applied to the phases above, and later invoices bill only the remaining fee for each phase.`
