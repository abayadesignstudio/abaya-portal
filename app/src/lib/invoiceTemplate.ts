/** Invoice templates: what an invoice shows. Stored in invoice_templates.options and copied onto each invoice
 *  (invoices.template_opts) so later template edits don't change invoices already sent. Missing keys use the defaults. */
export type TplOpts = {
  title: string                                   // heading on the invoice ("Invoice", "Statement of Services", …)
  cols: { fee: boolean; prev: boolean; pct: boolean } // phase table columns
  hours: 'detail' | 'summary'                     // hourly lines: who × hours × rate, or one line per phase
  expenses: 'itemized' | 'total'                  // reimbursables: each expense, or one total line
  period: boolean                                 // "Services through" / payment terms block
  address: boolean                                // project address under the project name
  account: boolean                                // account summary with prior unpaid balance (default for new invoices)
  footAgreement: boolean                          // "Your signed agreement is in your client portal"
  footDrawings: boolean                           // "Drawings are released once payment clears" (default for new invoices)
  footLate: boolean                               // late-charge terms line
  note: string                                    // default note printed on new invoices
  services: boolean                               // other items print as a "Services" table (description, quantity, rate, current due) with Subtotal / Invoice total
}
export const DEFAULT_TPL: TplOpts = {
  title: 'Invoice', cols: { fee: true, prev: true, pct: true }, hours: 'detail', expenses: 'itemized',
  period: true, address: false, account: true, footAgreement: true, footDrawings: true, footLate: false, note: '', services: false,
}
export function tplOf(raw: unknown): TplOpts {
  const r = (raw && typeof raw === 'object' ? raw : {}) as Partial<TplOpts>
  return { ...DEFAULT_TPL, ...r, cols: { ...DEFAULT_TPL.cols, ...(r.cols ?? {}) } }
}
export type Template = { id: string; name: string; options: unknown; is_default: boolean }
/** Hourly line without its per-person breakdown: "CD · Construction Documents — 12 h (Jo 8 h × $150; …)" → "… — 12 h". */
export const hoursSummary = (d: string) => d.replace(/\s*\([^()]*×[^()]*\)\s*$/, '')
