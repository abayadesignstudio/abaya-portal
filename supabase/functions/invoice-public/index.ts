// Public invoice data for the no-login invoice page. Only the invoice whose
// unguessable view_token is given; records a "viewed" event.
import { admin, json, CORS, staffCaller } from './mail.ts'

// The firm's own addresses (and anyone signed in as staff) never count as the client opening or viewing.
const isFirm = (email: string | null) => !!email && /@abayadesignstudio\.com$/i.test(email.trim())

// billing_basis 'schedule:{"label","due","pct"}' = a payment from the agreement's payment schedule (see app/src/lib/billingBasis.ts)
function schedOf(b: string | null) {
  if (!b?.startsWith('schedule:')) return null
  try { const j = JSON.parse(b.slice(9)); return { label: String(j.label ?? 'Payment'), due: String(j.due ?? ''), pct: Number(j.pct) || undefined } } catch { return { label: 'Payment', due: '' } }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  const q = new URL(req.url).searchParams
  const token = q.get('token') ?? '', r = q.get('r') ?? ''
  if (token === 'sample') return json(await sample())
  if (!/^[0-9a-f-]{36}$/i.test(token)) return json({ error: 'Not found' }, 404)
  const db = admin()
  const { data: inv } = await db.from('invoices')
    .select('id, number, status, issue_date, due_date, terms_days, period_start, period_end, total, amount_paid, note, allow_card, allow_ach, pass_card_fee, pass_ach_fee, billing_basis, allow_wire, allow_zelle, template_opts, client_id, projects(number, name, sector, address), clients(name)')
    .eq('view_token', token).maybeSingle()
  if (!inv || inv.status === 'draft' || inv.status === 'void') return json({ error: 'Not found' }, 404)
  const { data: lines } = await db.from('invoice_lines').select('kind, phase_id, description, pct_to_date, amount, sort').eq('invoice_id', inv.id).order('sort')
  // phase lines: the phase's fee and what earlier open/paid invoices billed on it (template columns "Fee" and "Billed before")
  const phaseIds = [...new Set((lines ?? []).filter((l) => l.kind === 'phase' && l.phase_id).map((l) => l.phase_id as string))]
  const fees: Record<string, number> = {}, prev: Record<string, number> = {}
  if (phaseIds.length) {
    const { data: ph } = await db.from('phases').select('id, fee').in('id', phaseIds)
    for (const x of ph ?? []) fees[x.id] = Number(x.fee) || 0
    const { data: older } = await db.from('invoice_lines').select('phase_id, amount, invoice_id, invoices!inner(status, issue_date)').in('phase_id', phaseIds).in('kind', ['phase', 'hourly']).neq('invoice_id', inv.id)
    // deno-lint-ignore no-explicit-any
    for (const l of (older ?? []) as any[]) if (['open', 'paid'].includes(l.invoices?.status) && (!inv.issue_date || (l.invoices?.issue_date ?? '') <= inv.issue_date)) prev[l.phase_id] = (prev[l.phase_id] ?? 0) + Number(l.amount)
  }
  const { data: lr } = await db.from('firm_settings').select('late_rate_monthly').eq('id', 1).maybeSingle()
  // does this client have anyone with a portal login? If not, the page leaves out the portal button and line.
  const { count: portalUsers } = inv.client_id ? await db.from('profiles').select('id', { count: 'exact', head: true }).eq('client_id', inv.client_id).eq('role', 'client') : { count: 0 }

  // extra PDFs attached to the invoice: short-lived download links
  const { data: fl } = await db.from('invoice_files').select('name, path, size_bytes').eq('invoice_id', inv.id).order('created_at')
  const files: { name: string; url: string; size: number }[] = []
  for (const f of fl ?? []) {
    const { data: s } = await db.storage.from('invoice-files').createSignedUrl(f.path, 3600, { download: f.name })
    if (s?.signedUrl) files.push({ name: f.name, url: s.signedUrl, size: f.size_bytes })
  }

  let recipient: string | null = null
  if (/^[0-9a-f-]{36}$/i.test(r)) {
    const { data: rc } = await db.from('invoice_recipients').select('email').eq('track_token', r).eq('invoice_id', inv.id).maybeSingle()
    recipient = rc?.email ?? null
  }
  const since = new Date(Date.now() - 10 * 60000).toISOString()
  let dup = db.from('invoice_events').select('id', { count: 'exact', head: true }).eq('invoice_id', inv.id).eq('kind', 'viewed').gte('at', since)
  dup = recipient ? dup.eq('recipient', recipient) : dup.is('recipient', null)
  const { count } = await dup
  if (!count && !isFirm(recipient) && !(await staffCaller(req))) await db.from('invoice_events').insert({ invoice_id: inv.id, kind: 'viewed', recipient })

  // wire instructions: only on this page (never emailed), only when the invoice allows wire and Settings has them
  let wire = null
  if (inv.allow_wire && inv.status === 'open') {
    const { data: fs } = await db.from('firm_settings').select('phone, wire_bank_name, wire_bank_address, wire_account_name, wire_routing, wire_account, wire_swift, wire_notes').eq('id', 1).maybeSingle()
    if (fs?.wire_routing && fs?.wire_account) wire = { bank_name: fs.wire_bank_name, bank_address: fs.wire_bank_address, account_name: fs.wire_account_name, routing: fs.wire_routing,
      account: fs.wire_account, swift: fs.wire_swift, notes: fs.wire_notes, phone: fs.phone }
  }
  // Zelle: name + email/phone (+ the bank's QR link), only when the invoice allows it and Settings has an email or phone
  let zelle = null
  if (inv.allow_zelle && inv.status === 'open') {
    const { data: zs } = await db.from('firm_settings').select('zelle_name, zelle_email, zelle_phone, zelle_qr').eq('id', 1).maybeSingle()
    if (zs?.zelle_email || zs?.zelle_phone) zelle = { name: zs.zelle_name, email: zs.zelle_email, phone: zs.zelle_phone, qr: zs.zelle_qr }
  }
  // card only while the card fee would stay at or under $500 (same rule as invoice-pay / _shared/stripe.ts)
  const due = Math.max(0, Number(inv.total) - Number(inv.amount_paid))
  const cardTooBig = Math.round((due * 0.029 + 0.3) * 100) / 100 > 500
  // deno-lint-ignore no-explicit-any
  const p = inv.projects as any, c = inv.clients as any
  return json({
    number: inv.number, status: inv.status, issue_date: inv.issue_date, due_date: inv.due_date, terms_days: inv.terms_days,
    period_start: inv.period_start, period_end: inv.period_end, total: Number(inv.total), amount_paid: Number(inv.amount_paid), note: inv.note,
    allow_card: inv.allow_card && !cardTooBig, card_limited: inv.allow_card && cardTooBig, allow_ach: inv.allow_ach, pass_card_fee: inv.pass_card_fee, pass_ach_fee: inv.pass_ach_fee,
    pay_online: !!Deno.env.get('STRIPE_SECRET_KEY'), advance: inv.billing_basis === 'advance', sched: schedOf(inv.billing_basis), wire, zelle,
    files, template: inv.template_opts ?? null, has_portal: (portalUsers ?? 0) > 0, late_rate: Number(lr?.late_rate_monthly ?? 1.5),
    project: { number: p?.number ?? '', name: p?.name ?? '', sector: p?.sector ?? null, address: p?.address ?? null }, client: c?.name ?? null,
    lines: (lines ?? []).map((l) => ({ kind: l.kind, description: l.description, pct_to_date: l.pct_to_date === null ? null : Number(l.pct_to_date), amount: Number(l.amount),
      ...(l.kind === 'phase' && l.phase_id ? { fee: fees[l.phase_id] ?? null, prev: Math.round((prev[l.phase_id] ?? 0) * 100) / 100 } : {}) })),
  })
})

// Sample invoice for previewing the page (?t=sample). Made-up client and amounts; only the Zelle details are real
// (they're meant to be shared). Wire details are never included here. The page turns payment buttons off for it.
async function sample() {
  const { data: zs } = await admin().from('firm_settings').select('zelle_name, zelle_email, zelle_phone, zelle_qr').eq('id', 1).maybeSingle()
  const d = (n: number) => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10)
  return {
    sample: true, number: 'SAMPLE-001', status: 'open', issue_date: d(0), due_date: d(30), terms_days: 30, period_start: d(-30), period_end: d(-1),
    total: 4850, amount_paid: 0, note: null, allow_card: true, card_limited: false, allow_ach: true, pass_card_fee: false, pass_ach_fee: false,
    pay_online: !!Deno.env.get('STRIPE_SECRET_KEY'), advance: false, wire: null,
    zelle: zs?.zelle_email || zs?.zelle_phone ? { name: zs.zelle_name, email: zs.zelle_email, phone: zs.zelle_phone, qr: zs.zelle_qr } : null,
    project: { number: '2611A', name: 'Sample Residence', sector: 'residential' }, client: 'Sample Client',
    lines: [
      { kind: 'phase', description: 'Schematic Design', pct_to_date: 100, amount: 2400 },
      { kind: 'phase', description: 'Design Development', pct_to_date: 50, amount: 2100 },
      { kind: 'hourly', description: 'Site visit — 2.0 h', pct_to_date: null, amount: 300 },
      { kind: 'expense', description: 'Printing', pct_to_date: null, amount: 50 },
    ],
  }
}
