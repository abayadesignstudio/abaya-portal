import Combobox, { sectorColor } from '../components/Combobox'
import InvoiceFiles from './InvoiceFiles'
import { useEffect, useMemo, useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { supabase, money, SECTOR_COLOR, phaseLabel } from '../lib/supabase'
import { agreementCodes } from '../lib/fees'
import { parseBasis, scheduleBasis, schedNote } from '../lib/billingBasis'
import { DEFAULT_TPL, tplOf, type Template, type TplOpts } from '../lib/invoiceTemplate'
import { GLANCE_SELECT, billingKeys, keyOrder, payments, phaseKey, type Glance } from '../lib/agreementGlance'
import { sortPhases } from '../lib/projectContent'
import { useAuth } from '../lib/auth'
import { useLoad, must } from '../lib/useQuery'
import { todayIso, addDays, fmtDate, num, round2, cardFee, cardSurcharge, achFee, CARD_FEE_MAX, nextInvoiceNumber, displayStatus, emailInvoice } from '../lib/invoices'
import './invoices.css'
import RowMenu from '../components/RowMenu'
import logoSquare from '../assets/abaya-logo-square.png'

type Phase = { id: string; code: string; name?: string | null; parent_phase_id?: string | null; fee: number; status: string; billing?: string; agreement_key?: string | null }
type HourEntry = { id: string; phase_id: string; profile_id: string; work_date: string; minutes: number; bill_rate: number | null; role_label: string | null; invoice_id: string | null; profiles: { full_name: string | null; bill_rate: number | null } | null }
type Expense = { id: string; description: string; amount: number; spent_on: string; invoice_id: string | null }
type Item = { kind: string; description: string; amount: string }
type Project = { id: string; number: string; name: string; sector: string | null; address?: string | null; client_id: string | null; clients: { name: string; billing_email: string | null; address: string | null } | null }
type Inv = {
  id: string; number: string; project_id: string; client_id: string | null; status: string; period_start: string | null; period_end: string | null; issue_date: string | null
  terms_days: number; due_date: string | null; total: number; amount_paid: number; note: string | null; allow_card: boolean; allow_ach: boolean; pass_card_fee: boolean; pass_ach_fee: boolean
  reminders: boolean; hold_drawings: boolean; email_subject: string | null; email_message: string | null; agreement_mode: string; show_prior_balance: boolean; sent_at: string | null; billing_basis?: string | null; allow_wire?: boolean; allow_zelle?: boolean; template_id?: string | null; template_opts?: unknown
}
type Line = { kind: string; phase_id: string | null; description: string; pct_to_date: number | null; amount: number; sort: number }

const STATUS_STYLE: Record<string, [string, string, string]> = { complete: ['Complete', '#344054', '#e4e7ec'], in_progress: ['In progress', '#fff', '#039855'], paused: ['Paused', '#fff', '#d92d20'], not_started: ['Not started', '#344054', '#fff'] }
const ITEM_LABEL: Record<string, string> = { late: 'Late charge', retainer: 'Retainer', tax: 'Sales tax', credit: 'Credit', other: '' }

export default function InvoiceBuilder() {
  const { id } = useParams()
  const [sp, setSp] = useSearchParams()
  const nav = useNavigate()
  const { profile } = useAuth()
  const [projectId, setProjectId] = useState<string>(sp.get('project') ?? '')

  // existing invoice (edit/view)
  const existing = useLoad(async () => {
    if (!id) return null
    const inv = must(await supabase.from('invoices').select('*').eq('id', id).single()) as unknown as Inv
    const lines = must(await supabase.from('invoice_lines').select('kind, phase_id, description, pct_to_date, amount, sort').eq('invoice_id', id).order('sort')) as Line[]
    const rc = must(await supabase.from('invoice_recipients').select('email, kind').eq('invoice_id', id)) as { email: string; kind: string }[]
    return { inv, lines, rc }
  }, [id])
  useEffect(() => { if (existing.data?.inv) setProjectId(existing.data.inv.project_id) }, [existing.data])

  const projects = useLoad(async () => must(await supabase.from('projects').select('id, number, name, status, sector').neq('number', 'OH').order('number', { ascending: false })) as { id: string; number: string; name: string; status: string; sector: string | null }[])

  const ctx = useLoad(async () => {
    if (!projectId) return null
    const p = must(await supabase.from('projects').select('id, number, name, sector, address, client_id, clients(name, billing_email, address)').eq('id', projectId).single()) as unknown as Project
    const allPhases = sortPhases(must(await supabase.from('phases').select('id, code, sort, name, parent_phase_id, fee, status, billing, agreement_key').eq('project_id', projectId)) as Phase[])
    const existingPhaseIds = new Set((existing.data?.lines ?? []).map((l) => l.phase_id).filter(Boolean) as string[])
    const billedLines = allPhases.length ? must(await supabase.from('invoice_lines').select('phase_id, amount, invoice_id, invoices!inner(status)').in('kind', ['phase', 'hourly']).in('phase_id', allPhases.map((x) => x.id))) as unknown as { phase_id: string; amount: number; invoice_id: string; invoices: { status: string } }[] : []
    const billedBefore: Record<string, number> = {}
    billedLines.filter((l) => l.invoice_id !== id && ['open', 'paid'].includes(l.invoices.status)).forEach((l) => { billedBefore[l.phase_id] = (billedBefore[l.phase_id] ?? 0) + Number(l.amount) })
    // hourly phases: hours not billed yet (or on this invoice), at each person's rate for the entry
    const hourlyIds = allPhases.map((x) => x.id) // every line, so switching one to Hourly here needs no reload
    const hours = hourlyIds.length ? (must(await supabase.from('time_entries').select('id, phase_id, profile_id, work_date, minutes, bill_rate, role_label, invoice_id, profiles(full_name, bill_rate)')
      .in('phase_id', hourlyIds).order('work_date')) as unknown as HourEntry[]).filter((t) => !t.invoice_id || t.invoice_id === id) : []
    const memberRates = Object.fromEntries((must(await supabase.from('project_members').select('profile_id, bill_rate').eq('project_id', projectId).not('bill_rate', 'is', null)) as { profile_id: string; bill_rate: number }[]).map((m) => [m.profile_id, Number(m.bill_rate)]))
    const expenses = must(await supabase.from('expenses').select('id, description, amount, spent_on, invoice_id').eq('project_id', projectId).eq('reimbursable', true).or('planned.is.null,planned.eq.false').order('spent_on')) as Expense[]
    const contacts = p.client_id ? must(await supabase.from('client_contacts').select('email, receives_invoices').eq('client_id', p.client_id)) as { email: string; receives_invoices: boolean }[] : []
    const pastDue = p.client_id ? (must(await supabase.from('invoices').select('id, number, total, amount_paid, due_date').eq('client_id', p.client_id).eq('status', 'open').lt('due_date', todayIso()).lte('issue_date', addDays(todayIso(), -15))) as { id: string; number: string; total: number; amount_paid: number; due_date: string }[]).filter((x) => x.id !== id) : []
    const settings = must(await supabase.from('firm_settings').select('late_rate_monthly, wire_routing, wire_account, zelle_email, zelle_phone').maybeSingle()) as { late_rate_monthly: number; wire_routing: string | null; wire_account: string | null; zelle_email: string | null; zelle_phone: string | null } | null
    const agreements = must(await supabase.from('agreements').select('id, title, status').eq('project_id', projectId).in('status', ['sent', 'signed'])) as { id: string; title: string; status: string }[]
    const allAg = must(await supabase.from('agreements').select(GLANCE_SELECT + ', status, created_at, split:doc->split').eq('project_id', projectId).neq('status', 'void').order('created_at')) as unknown as (Glance & { status: string })[]
    // phases to bill: what the published/signed agreement(s) include, plus any phase that has a fee or was billed before.
    // Empty phase rows the agreement leaves out (e.g. SD–CA on a CE-only agreement) stay off the invoice.
    const agreed = new Set(allAg.filter((a) => a.status === 'signed' || a.status === 'sent').flatMap((a) => agreementCodes({ split: (a as unknown as { split?: Record<string, string> | null }).split ?? null, ph: (a.ph ?? {}) as never, xph: a.xph ?? null })))
    const hoursOn = new Set(hours.map((t) => t.phase_id))
    const phases = agreed.size || allPhases.some((x) => Number(x.fee) > 0)
      ? allPhases.filter((x) => agreed.has(phaseKey(x)) || Number(x.fee) > 0 || (billedBefore[x.id] ?? 0) > 0 || hoursOn.has(x.id) || (id && existingPhaseIds.has(x.id)))
      : allPhases
    const templates = must(await supabase.from('invoice_templates').select('id, name, options, is_default').order('created_at')) as Template[]
    const glance = allAg.some((a) => a.status === 'signed') ? allAg.filter((a) => a.status === 'signed') : allAg.slice(-1)
    return { p, phases, billedBefore, hours, memberRates, expenses: expenses.filter((e) => !e.invoice_id || e.invoice_id === id), contacts, pastDue, lateRate: Number(settings?.late_rate_monthly ?? 1.5), wireReady: !!(settings?.wire_routing && settings?.wire_account), zelleReady: !!(settings?.zelle_email || settings?.zelle_phone), agreements, glance, templates }
  }, [projectId, id])

  // ---- editable state
  const [tab, setTab] = useState<'build' | 'send'>('build')
  const [view, setView] = useState<'invoice' | 'email'>('invoice')
  const [from, setFrom] = useState(''); const [to, setTo] = useState(todayIso())
  const [due, setDue] = useState<Record<string, string>>({})
  const [hidden, setHidden] = useState<string[]>([]) // phases removed from this invoice (kept with the invoice)
  const [exOn, setExOn] = useState<Record<string, boolean>>({}); const [markup, setMarkup] = useState(true)
  const [hrOn, setHrOn] = useState<Record<string, boolean>>({})
  const [hrOpen, setHrOpen] = useState(''); const [typeBusy, setTypeBusy] = useState('')
  const [items, setItems] = useState<Item[]>([])
  const [toList, setToList] = useState<string[]>([]); const [ccList, setCcList] = useState<string[]>([]); const [newTo, setNewTo] = useState(''); const [newCc, setNewCc] = useState('')
  const [subject, setSubject] = useState(''); const [message, setMessage] = useState(''); const [note, setNote] = useState('')
  const [issue, setIssue] = useState(todayIso()); const [terms, setTerms] = useState(0)
  const [opts, setOpts] = useState({ allow_card: false, allow_ach: true, allow_wire: true, allow_zelle: true, pass_card_fee: false, pass_ach_fee: false, reminders: true, hold_drawings: true, show_prior_balance: true, agreement_mode: 'link', billing_basis: 'progress' })
  const [busy, setBusy] = useState(false); const [err, setErr] = useState(''); const [ok, setOk] = useState('')
  const [hydrated, setHydrated] = useState('')
  // invoice template: what this invoice shows (Settings → Invoice templates); the invoice keeps its own copy
  const [tplId, setTplId] = useState('')
  const [tpl, setTpl] = useState<TplOpts>(DEFAULT_TPL)
  const applyTpl = (t: Template | undefined, fresh: boolean) => {
    const o = tplOf(t?.options); setTplId(t?.id ?? ''); setTpl(o)
    setOpts((x) => ({ ...x, show_prior_balance: o.account, hold_drawings: o.footDrawings, agreement_mode: o.footAgreement ? (x.agreement_mode === 'none' ? 'link' : x.agreement_mode) : 'none' }))
    if (fresh || !note.trim()) setNote(o.note)
  }

  // hydrate from an existing invoice, or defaults for a new one
  useEffect(() => {
    const c = ctx.data; if (!c) return
    const key = (id ?? 'new') + c.p.id
    if (hydrated === key) return
    const e = existing.data
    if (id && !e) return
    if (e) {
      const i = e.inv
      setFrom(i.period_start ?? ''); setTo(i.period_end ?? todayIso()); setIssue(i.issue_date ?? todayIso()); setTerms(i.terms_days ?? 0); setNote(i.note ?? '')
      setTplId(i.template_id ?? ''); setTpl(tplOf(i.template_opts ?? c.templates.find((t) => t.id === i.template_id)?.options))
      setHidden(((i.template_opts as { hiddenPhases?: string[] } | null)?.hiddenPhases ?? []).filter((x) => typeof x === 'string'))
      setSubject(i.email_subject ?? `Invoice ${i.number} — ${c.p.name}`); setMessage(i.email_message ?? defaultMessage(c.p, profile?.full_name))
      setOpts({ allow_card: i.allow_card, allow_ach: i.allow_ach, allow_wire: i.allow_wire ?? true, allow_zelle: i.allow_zelle ?? true, pass_card_fee: i.pass_card_fee, pass_ach_fee: i.pass_ach_fee, reminders: i.reminders, hold_drawings: i.hold_drawings, show_prior_balance: i.show_prior_balance, agreement_mode: i.agreement_mode, billing_basis: i.billing_basis ?? 'progress' })
      const d: Record<string, string> = {}; e.lines.filter((l) => l.kind === 'phase' && l.phase_id).forEach((l) => { d[l.phase_id!] = String(l.amount) }); setDue(d)
      setItems(e.lines.filter((l) => !['phase', 'hourly', 'expense', 'markup'].includes(l.kind)).map((l) => ({ kind: l.kind, description: l.description, amount: String(l.amount) })))
      setMarkup(e.lines.some((l) => l.kind === 'markup') || !e.lines.some((l) => l.kind === 'expense'))
      const on: Record<string, boolean> = {}; c.expenses.forEach((x) => { on[x.id] = x.invoice_id === id }); setExOn(on)
      const ho: Record<string, boolean> = {}; c.hours.forEach((t) => { ho[t.id] = t.invoice_id === id }); setHrOn(ho)
      setToList(e.rc.filter((r) => r.kind === 'to').map((r) => r.email)); setCcList(e.rc.filter((r) => r.kind === 'cc').map((r) => r.email))
    } else {
      const inv = c.contacts.filter((x) => x.receives_invoices).map((x) => x.email)
      setToList(inv.length ? inv : c.p.clients?.billing_email ? [c.p.clients.billing_email] : [])
      setCcList(profile?.email ? [profile.email] : [])
      setSubject(`Invoice — ${c.p.number} ${c.p.name}`); setMessage(defaultMessage(c.p, profile?.full_name))
      const on: Record<string, boolean> = {}; c.expenses.forEach((x) => { on[x.id] = true }); setExOn(on)
      const ho: Record<string, boolean> = {}; c.hours.forEach((t) => { ho[t.id] = true }); setHrOn(ho)
      setDue({}); setItems([]); setFrom('')
      applyTpl(c.templates.find((t) => t.is_default) ?? c.templates[0], true)
    }
    setHydrated(key)
  }, [ctx.data, existing.data, id, hydrated, profile])

  const locked = !!existing.data && existing.data.inv.status !== 'draft'
  const basis = parseBasis(opts.billing_basis)
  const nCols = [tpl.cols.fee, tpl.cols.prev, tpl.cols.pct].filter(Boolean).length
  const advance = basis.kind === 'advance' // down payment: phases billed ahead of the work, not for work done
  const sched = basis.kind === 'schedule' // a payment from the agreement's payment schedule, in the agreement's words
  const c = ctx.data
  // A new invoice gets its number when first saved; until then show the number it will get.
  const [nextNum, setNextNum] = useState('')
  useEffect(() => {
    if (id || !c) return
    let live = true
    nextInvoiceNumber(c.p.id, c.p.number).then((n) => { if (live) setNextNum(n) }).catch(() => {})
    return () => { live = false }
  }, [id, c])

  // ---- math
  const shown = useMemo(() => (c?.phases ?? []).filter((ph) => !hidden.includes(ph.id)), [c, hidden])
  const phaseRows = useMemo(() => shown.filter((ph) => ph.billing !== 'hourly').map((ph) => {
    const prev = c!.billedBefore[ph.id] ?? 0
    const d = num(due[ph.id]); const cum = prev + d; const fee = Number(ph.fee)
    return { ph, prev, d, cum, fee, pct: fee ? cum / fee * 100 : 0, over: cum > fee + 0.005, remain: fee - cum }
  }), [c, due, shown])
  const fixed = round2(phaseRows.reduce((a, r) => a + r.d, 0))
  // hourly phases: chosen entries × rate (entry's own rate, else the person's rate on this project, else their standard rate)
  const rateOf = (t: HourEntry) => Number(t.bill_rate ?? c?.memberRates[t.profile_id] ?? t.profiles?.bill_rate ?? 0)
  const hourlyRows = useMemo(() => shown.filter((ph) => ph.billing === 'hourly').map((ph) => {
    const all = (c?.hours ?? []).filter((t) => t.phase_id === ph.id)
    const sel = all.filter((t) => hrOn[t.id])
    const groups = new Map<string, { who: string; rate: number; hrs: number }>()
    sel.forEach((t) => { const rate = rateOf(t); const who = t.profiles?.full_name ?? 'Staff'; const k = who + '|' + rate; const g = groups.get(k) ?? { who, rate, hrs: 0 }; g.hrs += t.minutes / 60; groups.set(k, g) })
    const amt = round2([...groups.values()].reduce((a, g) => a + g.hrs * g.rate, 0))
    const hrs = sel.reduce((a, t) => a + t.minutes / 60, 0)
    return { ph, all, sel, groups: [...groups.values()], amt, hrs }
  }), [c, hrOn, shown]) // eslint-disable-line react-hooks/exhaustive-deps
  const hourly = round2(hourlyRows.reduce((a, r) => a + r.amt, 0))
  const exSel = (c?.expenses ?? []).filter((x) => exOn[x.id])
  const exBase = round2(exSel.reduce((a, x) => a + Number(x.amount), 0)); const exMark = markup ? round2(exBase * 0.1) : 0
  const extra = round2(items.reduce((a, x) => a + num(x.amount), 0))
  const total = round2(fixed + hourly + exBase + exMark + extra)
  const prior = round2((c?.pastDue ?? []).reduce((a, x) => a + Number(x.total) - Number(x.amount_paid), 0))
  const warn = [
    ...phaseRows.filter((r) => r.over).map((r) => `${phaseLabel(r.ph)} would be billed past 100% of its fee.`),
    ...phaseRows.filter((r) => r.d < 0).map((r) => `${phaseLabel(r.ph)} has a negative amount — use a Credit line instead.`),
  ]
  const dueDate = issue ? addDays(issue, terms) : ''
  // Fee type per line: saved to the phase (and its additional service), so the project page matches.
  const setFeeType = async (ph: Phase, billing: 'fixed' | 'hourly') => {
    setTypeBusy(ph.id); setErr('')
    const { error } = await supabase.from('phases').update({ billing }).eq('id', ph.id)
    setTypeBusy('')
    if (error) return setErr(`Couldn’t change the fee type: ${error.message}`)
    ctx.setData((d) => d ? { ...d, phases: d.phases.map((x) => (x.id === ph.id ? { ...x, billing } : x)) } : d)
    if (billing === 'hourly') { const d = { ...due }; delete d[ph.id]; setDue(d); setHrOpen(ph.id) }
  }
  // Signed agreement's payment schedule: fill the phase lines a payment covers, in phase order, up to each phase's remaining fee.
  const [payMsg, setPayMsg] = useState('')
  const schedRows = (c?.glance ?? []).map((g) => {
    const keys = new Set(billingKeys(g)), order = keyOrder(g)
    const phs = (c?.phases ?? []).filter((ph) => keys.has(phaseKey(ph)) && ph.billing !== 'hourly')
    const billed = phs.reduce((a, ph) => a + (c!.billedBefore[ph.id] ?? 0), 0)
    return { g, phs, billed, order, pays: payments(g).map((p) => ({ ...p, left: Math.max(0, round2(Math.min(p.amount, p.through - billed))) })) }
  })
  const payName = (ph: Phase) => (ph.code === 'CU' ? ph.name?.trim() || 'custom phase' : ph.code)
  const billPayment = (s: (typeof schedRows)[number], p: (typeof schedRows)[number]['pays'][number]) => {
    const pool = (p.codes.length ? s.phs.filter((ph) => p.codes.includes(phaseKey(ph))) : s.phs).sort((a, b) => s.order.indexOf(phaseKey(a)) - s.order.indexOf(phaseKey(b)))
    let left = p.left; const next = { ...due }
    for (const ph of pool) {
      if (left <= 0.004) break
      const room = round2(Number(ph.fee) - (c!.billedBefore[ph.id] ?? 0) - num(next[ph.id]))
      const add = round2(Math.min(room, left)); if (add <= 0) continue
      next[ph.id] = String(round2(num(next[ph.id]) + add)); left = round2(left - add)
    }
    setDue(next)
    setOpts((o) => ({ ...o, billing_basis: scheduleBasis(p.label, p.due, p.pct) }))
    setPayMsg(left > 0.004 ? `${p.label}: ${money(p.left - left)} filled; ${money(left)} didn’t fit in the remaining fees of ${pool.map(payName).join(', ') || 'its phases'}. Check the phase fees.` : `${p.label} (${money(p.left)}) filled into ${pool.filter((ph) => num(next[ph.id]) !== num(due[ph.id])).map(payName).join(', ')}. Adjust the lines below if needed.`)
  }
  const setPct = (ph: Phase, prev: number, v: string) => { const p = num(v); setDue({ ...due, [ph.id]: String(round2(p / 100 * Number(ph.fee) - prev)) }) }
  const addItem = (kind: string) => {
    const amount = kind === 'late' ? String(round2(prior * (c?.lateRate ?? 1.5) / 100)) : kind === 'credit' ? '-0' : '0'
    const description = kind === 'late' ? `Late charge — ${c?.pastDue.map((x) => x.number).join(', ')} at ${c?.lateRate ?? 1.5}% per month (Agreement §6.5)` : ITEM_LABEL[kind]
    setItems([...items, { kind, description, amount }])
  }

  const hidePhase = (ph: Phase) => {
    setHidden([...hidden, ph.id])
    if (due[ph.id] !== undefined) { const d = { ...due }; delete d[ph.id]; setDue(d) }
    const offs = (c?.hours ?? []).filter((t) => t.phase_id === ph.id && hrOn[t.id])
    if (offs.length) { const h = { ...hrOn }; offs.forEach((t) => { h[t.id] = false }); setHrOn(h) }
  }

  // ---- persistence
  const buildLines = (): Omit<Line, 'sort'>[] => [
    ...phaseRows.filter((r) => r.d !== 0).map((r) => ({ kind: 'phase', phase_id: r.ph.id, description: `${r.ph.code} · ${phaseLabel(r.ph)}${advance ? ' — billed in advance' : sched ? ` — ${basis.label}` : ''}`, pct_to_date: round2(r.pct), amount: round2(r.d) })),
    ...hourlyRows.filter((r) => r.amt).map((r) => ({ kind: 'hourly', phase_id: r.ph.id, pct_to_date: null, amount: r.amt,
      description: `${r.ph.code === 'CU' ? '' : r.ph.code + ' · '}${phaseLabel(r.ph)} — ${r.hrs.toFixed(2).replace(/\.?0+$/, '')} h (${r.groups.map((g) => `${g.who} ${g.hrs.toFixed(2).replace(/\.?0+$/, '')} h × ${money(g.rate)}`).join('; ')})` })),
    ...exSel.map((x) => ({ kind: 'expense', phase_id: null, description: x.description, pct_to_date: null, amount: Number(x.amount) })),
    ...(exMark ? [{ kind: 'markup', phase_id: null, description: 'Service fee on reimbursables, 10% (Agreement §8.2)', pct_to_date: null, amount: exMark }] : []),
    ...items.filter((x) => x.description.trim() || num(x.amount)).map((x) => ({ kind: x.kind, phase_id: null, description: x.description.trim() || (ITEM_LABEL[x.kind] || 'Other'), pct_to_date: null, amount: round2(num(x.amount)) })),
  ]
  const save = async (): Promise<string | null> => {
    if (!c) return null
    if (warn.length) { setErr(warn[0]); return null }
    setBusy(true); setErr('')
    try {
      const fields = {
        project_id: c.p.id, client_id: c.p.client_id, period_start: from || null, period_end: to || null, issue_date: issue || null, terms_days: terms, due_date: dueDate || null,
        subtotal: total, total, note: note || null, email_subject: subject, email_message: message, ...opts, template_id: tplId || null, template_opts: { ...tpl, hiddenPhases: hidden },
      }
      let invId = id ?? null
      if (invId) must(await supabase.from('invoices').update(fields).eq('id', invId))
      else {
        const number = await nextInvoiceNumber(c.p.id, c.p.number)
        invId = (must(await supabase.from('invoices').insert({ ...fields, number, status: 'draft', created_by: profile!.id }).select('id').single()) as { id: string }).id
        await supabase.from('invoice_events').insert({ invoice_id: invId, kind: 'created', actor: profile!.id })
      }
      must(await supabase.from('invoice_lines').delete().eq('invoice_id', invId))
      const lines = buildLines().map((l, i) => ({ ...l, invoice_id: invId, sort: i }))
      if (lines.length) must(await supabase.from('invoice_lines').insert(lines))
      must(await supabase.from('invoice_recipients').delete().eq('invoice_id', invId))
      const rc = [...toList.map((e) => ({ invoice_id: invId, email: e, kind: 'to' })), ...ccList.map((e) => ({ invoice_id: invId, email: e, kind: 'cc' }))]
      if (rc.length) must(await supabase.from('invoice_recipients').insert(rc))
      // tie the chosen hours to this invoice (so they're billed once), release the rest
      must(await supabase.rpc('bill_hours', { p_invoice: invId, p_entries: hourlyRows.flatMap((r) => r.sel.map((t) => t.id)) }))
      // attach chosen reimbursables to this invoice, release the rest
      const onIds = exSel.map((x) => x.id); const offIds = c.expenses.filter((x) => !exOn[x.id] && x.invoice_id === invId).map((x) => x.id)
      if (onIds.length) must(await supabase.from('expenses').update({ invoice_id: invId }).in('id', onIds))
      if (offIds.length) must(await supabase.from('expenses').update({ invoice_id: null }).in('id', offIds))
      setBusy(false)
      return invId
    } catch (x) { setErr(x instanceof Error ? x.message : String(x)); setBusy(false); return null }
  }
  const saveDraft = async () => { const invId = await save(); if (invId) { setOk('Draft saved.'); if (!id) nav(`/invoices/${invId}`, { replace: true }); else existing.reload() } }
  const send = async () => {
    if (!toList.length) return setErr('Add at least one recipient.')
    if (total <= 0) return setErr('The invoice total is $0.')
    const invId = await save(); if (!invId) return
    setBusy(true); setErr(''); setOk('')
    const r = await emailInvoice(invId, 'invoice')
    setBusy(false)
    if (r.ok) setOk(r.message); else setErr(r.message)
    if (!id) nav(`/invoices/${invId}`, { replace: true }); else existing.reload()
  }
  // Issue without email: the invoice goes live (open) and you get its link to send yourself, e.g. from Gmail.
  const [issuedLink, setIssuedLink] = useState('')
  const issueNow = async () => {
    if (total <= 0) return setErr('The invoice total is $0.')
    if (!window.confirm('Issue this invoice without emailing it? It becomes open (no longer a draft) and you get its link to send yourself.')) return
    const invId = await save(); if (!invId) return
    setBusy(true); setErr(''); setOk('')
    const { error } = await supabase.from('invoices').update({ status: 'open', sent_at: new Date().toISOString() }).eq('id', invId).eq('status', 'draft')
    const { data: iv } = await supabase.from('invoices').select('view_token').eq('id', invId).single()
    const { data: fs } = await supabase.from('firm_settings').select('public_base_url').eq('id', 1).maybeSingle()
    setBusy(false)
    if (error || !iv) return setErr(error?.message ?? 'Couldn’t issue the invoice.')
    const link = `${String((fs as { public_base_url?: string } | null)?.public_base_url ?? location.origin + location.pathname).replace(/\/$/, '')}/invoice/?t=${(iv as { view_token: string }).view_token}`
    await supabase.from('invoice_events').insert({ invoice_id: invId, kind: 'sent', actor: profile!.id, detail: 'Issued without email; link copied to send by hand' })
    setIssuedLink(link)
    try { await navigator.clipboard.writeText(link); setOk('Invoice issued. Its link is copied: paste it into your email to the client.') } catch { setOk('Invoice issued. Copy its link below and paste it into your email to the client.') }
    if (!id) nav(`/invoices/${invId}`, { replace: true }); else existing.reload()
  }
  const remind = async () => {
    if (!id) return
    if (!toList.length && !ccList.length) return setErr('Add at least one email to send the reminder to.')
    setBusy(true); setErr(''); setOk('')
    const r = await emailInvoice(id, 'reminder')
    setBusy(false)
    if (r.ok) { setOk(r.message); existing.reload() } else setErr(r.message)
  }

  // ---- render
  if (existing.error) return <p className="err">{existing.error}</p>
  if (!projectId) return (
    <div className="stack">
      <Link to="/invoices" style={{ fontWeight: 700, textDecoration: 'none' }}>‹ Invoices</Link>
      <h1>New invoice</h1>
      <div className="card pad stack" style={{ maxWidth: 520 }}>
        <Combobox id="ib-proj" label="Project" placeholder="Search projects" value="" onChange={(v) => { if (!v) return; setProjectId(v); setSp({ project: v }, { replace: true }) }}
          options={[...(projects.data ?? []).filter((p) => p.status !== 'complete'), ...(projects.data ?? []).filter((p) => p.status === 'complete')]
            .map((p) => ({ value: p.id, chip: p.number, color: sectorColor(p.sector), label: p.name, group: p.status === 'complete' ? 'Complete' : undefined }))} />
      </div>
    </div>)
  if (ctx.error || existing.error) return <p className="err" role="alert">Couldn’t load this invoice: {ctx.error || existing.error}</p>
  if (!c || (id && !existing.data)) return <p>Loading…</p>

  const inv = existing.data?.inv
  const number = inv?.number ?? (nextNum || `${c.p.number}-###`)
  const st = inv ? displayStatus({ status: inv.status as never, due_date: inv.due_date, total: inv.total, amount_paid: inv.amount_paid }) : { label: 'Draft', color: '#5f6368' }
  const sec = { padding: '18px 20px' }
  const tog = (k: keyof typeof opts, label: string, hint?: string) => <label className="tog"><input type="checkbox" disabled={locked} checked={opts[k] as boolean} onChange={(e) => setOpts({ ...opts, [k]: e.target.checked })} /><span>{label}{hint && <small>{hint}</small>}</span></label>
  // A sent invoice that is still open keeps its recipients editable, so a reminder can go to someone new (or skip someone).
  // Those changes save straight away, one address at a time, so everyone else keeps their own tracked link.
  const rcptOpen = !locked || inv?.status === 'open'
  const saveRcpt = async (kind: 'to' | 'cc', email: string, on: boolean) => {
    if (!locked || !id) return true
    setErr(''); setOk('')
    const r = on ? await supabase.from('invoice_recipients').insert({ invoice_id: id, email, kind })
      : await supabase.from('invoice_recipients').delete().eq('invoice_id', id).eq('email', email).eq('kind', kind)
    if (r.error) { setErr(r.error.message); return false }
    return true
  }
  const addTo = async () => { const v = newTo.trim(); if (/.+@.+\..+/.test(v) && !toList.includes(v) && (await saveRcpt('to', v, true))) { setToList([...toList, v]); setNewTo('') } }
  const addCc = async () => { const v = newCc.trim(); if (/.+@.+\..+/.test(v) && !ccList.includes(v) && (await saveRcpt('cc', v, true))) { setCcList([...ccList, v]); setNewCc('') } }
  const chips = (list: string[], setList: (v: string[]) => void, val: string, setVal: (v: string) => void, label: string, idp: string, add: () => void) => (
    <div><p className="l" style={{ margin: '0 0 5px' }}>{label}</p>
      <div className="row" style={{ gap: 6 }}>{list.map((e) => <span key={e} className="chip">{e}{rcptOpen && <button type="button" aria-label={`Remove ${e}`} onClick={async () => { if (await saveRcpt(label === 'To' ? 'to' : 'cc', e, false)) setList(list.filter((x) => x !== e)) }}>×</button>}</span>)}{list.length === 0 && <span className="muted" style={{ fontSize: 13 }}>None</span>}</div>
      {rcptOpen && <div className="row" style={{ marginTop: 6, flexWrap: 'nowrap' }}><label className="sr" htmlFor={idp}>Add {label}</label><input id={idp} className="input" placeholder="Add email" value={val} onChange={(e) => setVal(e.target.value)}
        onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); add() } }} /><button type="button" className="btn small secondary" onClick={add}>Add</button></div>}
    </div>)
  const wireOn = opts.allow_wire && !!c.wireReady
  const zelleOn = opts.allow_zelle && !!c.zelleReady
  const cardTooBig = cardFee(total) > CARD_FEE_MAX // card is never offered when its fee would top $500
  const cardOn = opts.allow_card && !cardTooBig
  const payWays = [opts.allow_ach ? 'bank (ACH)' : '', zelleOn ? 'Zelle' : '', wireOn ? 'wire' : '', cardOn ? 'card' : ''].filter(Boolean).join(', ').replace(/, ([^,]*)$/, ' or $1') || 'check'

  return (
    <div className="stack">
      <Link to="/invoices" style={{ fontWeight: 700, textDecoration: 'none' }}>‹ Invoices</Link>
      <div className="row between">
        <h1 className="row" style={{ gap: 10 }}>Invoice {number} <span className="muted" style={{ fontWeight: 400 }}>for</span>
          <span className="tag" style={{ background: SECTOR_COLOR[c.p.sector ?? ''] ?? '#6b7280', height: 26, fontSize: 14 }}>{c.p.number}</span>{c.p.name}
          <span className="status" style={{ color: st.color }}>{st.label}</span></h1>
        <p style={{ margin: 0 }}>Invoice total <strong className="num" style={{ fontSize: 20 }}>{money(total)}</strong></p>
      </div>
      {locked && <p className="ok" style={{ margin: 0 }}>This invoice has been {inv?.status === 'paid' ? 'paid' : 'sent'}, so it’s locked. Record payments from the Invoices list.</p>}
      {ok && <p className="ok" role="status" style={{ margin: 0 }}>{ok}</p>}
      {err && <p className="err" role="alert" style={{ margin: 0 }}>{err}</p>}
      <div role="tablist" className="row" style={{ gap: 22, borderBottom: '1px solid #ddd8ce' }}>
        {(['build', 'send'] as const).map((t, i) => <button key={t} role="tab" aria-selected={tab === t} onClick={() => setTab(t)}
          style={{ minHeight: 42, padding: '0 2px', border: 0, borderBottom: `3px solid ${tab === t ? 'var(--navy)' : 'transparent'}`, background: 'none', font: '700 16px Arial', color: tab === t ? 'var(--text)' : 'var(--muted)', cursor: 'pointer' }}>{i + 1}. {t === 'build' ? 'Build' : 'Review & send'}</button>)}
      </div>

      {tab === 'build' && <>
        {(c.templates ?? []).length > 0 && <div className="row ib-tpl" style={{ gap: 10, alignItems: 'center', flexWrap: 'wrap' }}>
          <label htmlFor="ib-tpl" style={{ fontWeight: 700 }}>Template</label>
          <select id="ib-tpl" className="input" style={{ width: 'auto', minWidth: 220 }} disabled={locked} value={tplId} onChange={(e) => applyTpl(c.templates.find((t) => t.id === e.target.value), false)}>
            {!tplId && <option value="">Standard layout</option>}
            {c.templates.map((t) => <option key={t.id} value={t.id}>{t.name}{t.is_default ? ' (default)' : ''}</option>)}</select>
          <Link to="/settings/invoice-templates" className="muted" style={{ fontSize: 13 }}>Edit templates in Settings</Link></div>}
        <section className="card stack" style={sec}>
          <div className="row between" style={{ alignItems: 'flex-end' }}>
            <div className="stack" style={{ gap: 8 }}>
              <h2>Architecture services</h2>
              <div className="ib-basis" role="radiogroup" aria-label="What this invoice bills for">
                {([['progress', 'Work done'], ['advance', 'Down payment (in advance)']] as const).map(([k, l]) => <button key={k} type="button" role="radio" aria-checked={basis.kind === k} disabled={locked}
                  className={basis.kind === k ? 'on' : ''} onClick={() => setOpts({ ...opts, billing_basis: k })}>{l}</button>)}
                {sched && <button type="button" role="radio" aria-checked className="on" disabled={locked}>Agreement: {basis.label}</button>}
              </div>
            </div>
            <div className="row" style={{ alignItems: 'flex-end' }}>
              <div><label className="l" htmlFor="ib-from">{advance ? 'Covers work from' : 'Services from'}</label><input id="ib-from" type="date" className="input" disabled={locked} value={from} onChange={(e) => setFrom(e.target.value)} /></div>
              <div><label className="l" htmlFor="ib-to">through</label><input id="ib-to" type="date" className="input" disabled={locked} value={to} onChange={(e) => setTo(e.target.value)} /></div>
            </div>
          </div>
          {!locked && schedRows.filter((x) => x.pays.length).map((x) => <div key={x.g.id} className="ib-sched">
            <strong>Payment schedule — {x.g.title}</strong>{(x.g as Glance & { status?: string }).status !== 'signed' && <span style={{ fontSize: 13, color: '#b54708' }}>This agreement isn’t recorded as signed yet. Record the signed copy on the project’s Contract tab to lock its fees.</span>}
            <span className="muted" style={{ fontSize: 13 }}>From the signed agreement. Billed so far on its phases: {money(x.billed)} of {money(Number(x.g.total_fee) || 0)}.</span>
            <ul>{x.pays.map((p) => <li key={p.i}>
              <span><strong>{p.label}</strong> · {money(p.amount)} <span className="muted">({p.pct}%)</span>{p.due && <><br /><span className="muted" style={{ fontSize: 13 }}>{p.due}{p.phaseText ? ` · ${p.phaseText}` : ''}</span></>}</span>
              {p.left <= 0.5 ? <span style={{ color: 'var(--green)', fontWeight: 700, fontSize: 13 }}>Billed</span>
                : <button type="button" className="btn small" onClick={() => billPayment(x, p)}>{p.left < p.amount - 0.5 ? `Bill the rest (${money(p.left)})` : 'Bill this payment'}</button>}
            </li>)}</ul>
            {payMsg && <p role="status" style={{ margin: 0, fontSize: 13 }}>{payMsg}</p>}
          </div>)}
          {(c.phases.length === 0) ? <p className="muted" style={{ margin: 0 }}>This project has no phases yet. <Link to={`/projects/${c.p.id}`}>Add phases and fees on the project page</Link>, or bill with Other items below.</p> : (
            <div style={{ overflowX: 'auto' }}><div style={{ minWidth: 1000 }}>
              <div className="ib-cols" style={{ padding: '8px 0', borderBottom: '1px solid var(--line)', fontSize: 12, fontWeight: 700, letterSpacing: '.04em', textTransform: 'uppercase', color: 'var(--muted)' }}>
                <span>Phase</span><span>Fee type</span><span style={{ textAlign: 'right' }}>Fee</span><span style={{ textAlign: 'right' }}>Billed before</span><span>Status</span><span style={{ textAlign: 'right' }}>{advance ? '% billed / hours' : '% complete / hours'}</span><span style={{ textAlign: 'right' }}>This invoice ($)</span><span style={{ textAlign: 'right' }}>Remaining</span></div>
              {shown.map((ph) => {
                const nameCell = (ph: Phase) => <span style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                  {!locked && <button type="button" className="ib-rm" aria-label={`Remove ${ph.code} ${phaseLabel(ph)} from this invoice`} title="Remove from this invoice" onClick={() => hidePhase(ph)}>×</button>}<PhaseName ph={ph} /></span>
                const s = STATUS_STYLE[ph.status] ?? STATUS_STYLE.not_started
                const typeSel = <span><label className="sr" htmlFor={'ft' + ph.id}>{phaseLabel(ph)} fee type</label>
                  <select id={'ft' + ph.id} className="input" style={{ minHeight: 36, padding: '0 8px' }} disabled={locked || typeBusy === ph.id} value={ph.billing === 'hourly' ? 'hourly' : 'fixed'} onChange={(e) => setFeeType(ph, e.target.value as 'fixed' | 'hourly')}>
                    <option value="fixed">Fixed</option><option value="hourly">Hourly</option></select></span>
                const status = <span><span className="status" style={{ color: s[1], background: s[2] }}>{s[0]}</span></span>
                const r = phaseRows.find((x) => x.ph.id === ph.id)
                if (r) return (
                  <div key={ph.id} className="ib-cols" style={{ padding: '10px 0', borderBottom: '1px solid #efece6' }}>
                    {nameCell(ph)}{typeSel}
                    <span className="num" style={{ textAlign: 'right' }}>{money(r.fee)}</span>
                    <span className="num" style={{ textAlign: 'right' }}>{money(r.prev)} <span className="muted">({r.fee ? Math.round(r.prev / r.fee * 100) : 0}%)</span></span>
                    {status}
                    <PctInput label={`${phaseLabel(ph)} ${advance ? 'percent billed to date' : 'percent complete to date'}`} value={round2(r.pct)} disabled={locked} bad={r.over} onCommit={(v) => setPct(ph, r.prev, v)} />
                    <label style={{ position: 'relative', display: 'block' }}><span className="sr">{phaseLabel(ph)} amount this invoice</span>
                      <span aria-hidden="true" className="muted" style={{ position: 'absolute', left: 10, top: 12 }}>$</span>
                      <input className="input num" inputMode="decimal" disabled={locked} style={{ textAlign: 'right', paddingLeft: 22, borderColor: r.over ? '#d92d20' : undefined }} value={due[ph.id] ?? ''} placeholder="0" onChange={(e) => setDue({ ...due, [ph.id]: e.target.value })} /></label>
                    <span className="num" style={{ textAlign: 'right', color: r.remain < -0.005 ? '#b42318' : undefined }}>{money(r.remain)}</span>
                  </div>)
                const h = hourlyRows.find((x) => x.ph.id === ph.id)!
                const fee = Number(ph.fee), prev = c.billedBefore[ph.id] ?? 0, open = hrOpen === ph.id
                return (<div key={ph.id} style={{ borderBottom: '1px solid #efece6' }}>
                  <div className="ib-cols" style={{ padding: '10px 0' }}>
                    {nameCell(ph)}{typeSel}
                    <span className="num" style={{ textAlign: 'right' }}>{fee ? <>{money(fee)}<span className="muted" style={{ display: 'block', fontSize: 11 }}>budget</span></> : <span className="muted">—</span>}</span>
                    <span className="num" style={{ textAlign: 'right' }}>{money(prev)}</span>
                    {status}
                    <span style={{ textAlign: 'right' }}><button type="button" className="linkbtn num" aria-expanded={open} onClick={() => setHrOpen(open ? '' : ph.id)}>{h.hrs.toFixed(2)} h{h.all.length ? ` of ${h.all.reduce((a, t) => a + t.minutes / 60, 0).toFixed(2)}` : ''} {open ? '▴' : '▾'}</button></span>
                    <span className="num" style={{ textAlign: 'right', fontWeight: 700, paddingRight: 10 }}>{money(h.amt)}</span>
                    <span className="num" style={{ textAlign: 'right' }}>{fee ? money(fee - prev - h.amt) : <span className="muted">—</span>}</span>
                  </div>
                  {open && <div style={{ margin: '0 0 10px 24px' }}>
                    {h.all.length === 0 ? <p className="muted" style={{ margin: 0, fontSize: 13 }}><em>No unbilled hours logged to this line.</em></p>
                      : <div style={{ maxHeight: 240, overflow: 'auto' }}><table className="tbl" style={{ fontSize: 13 }}><tbody>
                        {h.all.map((t) => <tr key={t.id}><td style={{ width: 28 }}><input type="checkbox" aria-label={`Bill ${t.work_date} ${t.profiles?.full_name ?? ''}`} disabled={locked} checked={!!hrOn[t.id]} onChange={(e) => setHrOn({ ...hrOn, [t.id]: e.target.checked })} /></td>
                          <td>{t.work_date}</td><td>{t.profiles?.full_name ?? ''}{t.role_label ? <span className="muted"> · {t.role_label}</span> : null}</td>
                          <td className="num" style={{ textAlign: 'right' }}>{(t.minutes / 60).toFixed(2)} h</td><td className="num" style={{ textAlign: 'right' }}>{money(rateOf(t))}/h</td><td className="num" style={{ textAlign: 'right' }}>{money(t.minutes / 60 * rateOf(t))}</td></tr>)}
                      </tbody></table></div>}
                  </div>}
                </div>)
              })}
              {hidden.length > 0 && <p className="muted" style={{ margin: 0, padding: '8px 0', fontSize: 13, borderBottom: '1px solid #efece6' }}>Not on this invoice: {c.phases.filter((ph) => hidden.includes(ph.id)).map((ph, i) => <span key={ph.id}>{i ? ', ' : ''}{ph.code} {phaseLabel(ph)}{!locked && <> (<button type="button" className="linklike" onClick={() => setHidden(hidden.filter((x) => x !== ph.id))}>add back</button>)</>}</span>)}</p>}
              <div className="ib-cols" style={{ padding: '10px 0', fontWeight: 700 }}><span>Architecture services total</span><span /><span /><span /><span /><span /><span className="num" style={{ textAlign: 'right', paddingRight: 10 }}>{money(round2(fixed + hourly))}</span><span /></div>
            </div></div>)}
          {advance
            ? <p className="ib-adv" role="note"><strong>Down payment.</strong> Bill the phases this payment covers ahead of the work (for example SD 100%, DD 100%, CD 50%). The client’s invoice says “Billed in advance,” not “Complete,” and the amounts count toward each phase, so later invoices only bill what’s left. The project overview shows how much is billed ahead of the work.</p>
            : <p className="muted" style={{ margin: 0, fontSize: 13 }}><em>Fixed: type the percent complete to date, or the dollar amount — the other fills in; a phase can’t be billed past 100% of its fee. Hourly: bills the unbilled hours logged to that line at each person’s rate — click the hours to choose entries. Changing the fee type here changes it on the project too.</em></p>}
          {warn.length > 0 && <div role="alert" className="err">{warn.map((w) => <p key={w} style={{ margin: 0 }}>{w}</p>)}</div>}
        </section>
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(380px, 1fr))', gap: 16 }}>
          <section className="card stack" style={sec}>
            <div className="row between"><h2>Reimbursable expenses</h2><strong className="num">{money(exBase + exMark)}</strong></div>
            {c.expenses.length === 0 && <p className="muted" style={{ margin: 0, fontSize: 14 }}>No unbilled reimbursable expenses on this project.</p>}
            {c.expenses.map((x) => <label key={x.id} className="row" style={{ gap: 10, fontSize: 14, flexWrap: 'nowrap' }}><input type="checkbox" disabled={locked} checked={!!exOn[x.id]} onChange={(e) => setExOn({ ...exOn, [x.id]: e.target.checked })} style={{ width: 18, height: 18 }} /><span style={{ flex: 1 }}>{x.description} <span className="muted">· {fmtDate(x.spent_on)}</span></span><span className="num">{money(x.amount)}</span></label>)}
            {c.expenses.length > 0 && <label className="tog"><input type="checkbox" disabled={locked} checked={markup} onChange={(e) => setMarkup(e.target.checked)} /><span>Add 10% service fee<small>Agreement §8.2: reimbursables carry a 10% service fee.</small></span></label>}
          </section>
          <section className="card stack" style={sec}>
            <div className="row between"><h2>Other items</h2><strong className="num">{money(extra)}</strong></div>
            {items.map((x, i) => <div key={i} style={{ display: 'grid', gridTemplateColumns: 'minmax(0,1fr) 130px auto', gap: 8, alignItems: 'center' }}>
              <label className="sr" htmlFor={'it-d' + i}>Description</label><input id={'it-d' + i} className="input" disabled={locked} placeholder="Description" value={x.description} onChange={(e) => setItems(items.map((y, j) => (j === i ? { ...y, description: e.target.value } : y)))} />
              <label className="sr" htmlFor={'it-a' + i}>Amount</label><input id={'it-a' + i} className="input num" disabled={locked} inputMode="decimal" style={{ textAlign: 'right' }} value={x.amount} onChange={(e) => setItems(items.map((y, j) => (j === i ? { ...y, amount: e.target.value } : y)))} />
              {!locked && <RowMenu label="Item actions" items={[{ label: 'Remove', danger: true, onSelect: () => setItems(items.filter((_, j) => j !== i)) }]} />}
            </div>)}
            {!locked && <div className="row" style={{ gap: 8 }}>{prior > 0 && <button className="btn small secondary" onClick={() => addItem('late')}>+ Late charge</button>}
              {['retainer', 'tax', 'credit', 'other'].map((k) => <button key={k} className="btn small secondary" onClick={() => addItem(k)}>+ {k === 'other' ? 'Other' : ITEM_LABEL[k]}</button>)}</div>}
            {prior > 0 && <div style={{ padding: '10px 12px', borderRadius: 8, background: '#fdf1dc', fontSize: 14 }} className="stack">
              <span><strong>{c.p.clients?.name} still owes {money(prior)}</strong> on {c.pastDue.map((x) => x.number).join(', ')} (past due).</span>
              {tog('show_prior_balance', 'Show the unpaid balance on this invoice')}
              <small className="muted">“+ Late charge” fills in {c.lateRate}% per month on that balance (Agreement §6.5).</small></div>}
          </section>
        </div>
        <div className="row between">
          {!locked ? <button className="btn secondary" disabled={busy} onClick={saveDraft}>Save draft</button> : <span />}
          <button className="btn" onClick={() => setTab('send')}>Next: Review &amp; send ›</button>
        </div>
      </>}

      {tab === 'send' && <div className="ib-send">
        <div className="stack">
          <section className="card stack" style={sec}>
            <h2>Recipients</h2>
            {chips(toList, setToList, newTo, setNewTo, 'To', 'ib-to-new', addTo)}
            {chips(ccList, setCcList, newCc, setNewCc, 'Cc', 'ib-cc-new', addCc)}
            {locked && inv?.status === 'open' && <small className="muted">“Send reminder” goes to everyone listed here. Add or remove addresses first; changes save as you make them.</small>}
            <div><label className="l" htmlFor="ib-sub">Subject</label><input id="ib-sub" className="input" disabled={locked} value={subject} onChange={(e) => setSubject(e.target.value)} /></div>
            <div><label className="l" htmlFor="ib-msg">Message</label><textarea id="ib-msg" className="input" rows={5} disabled={locked} value={message} onChange={(e) => setMessage(e.target.value)} /></div>
            <div><label className="l" htmlFor="ib-note">Note printed on the invoice (optional)</label><textarea id="ib-note" className="input" rows={4} disabled={locked} value={note} onChange={(e) => setNote(e.target.value)} style={{ resize: 'vertical' }} /><small className="muted">Press Enter for a new line; leave a blank line between paragraphs.</small></div>
            <InvoiceFiles invoiceId={id ?? null} locked={locked} ensureId={async () => { const invId = await save(); if (invId && !id) nav(`/invoices/${invId}`, { replace: true }); return invId }} />
          </section>
          <section className="card stack" style={sec}>
            <h2>Dates</h2>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
              <div><label className="l" htmlFor="ib-iss">Issue date</label><input id="ib-iss" type="date" className="input" disabled={locked} value={issue} onChange={(e) => setIssue(e.target.value)} /></div>
              <div><label className="l" htmlFor="ib-terms">Terms</label><select id="ib-terms" className="input" disabled={locked} value={terms} onChange={(e) => setTerms(Number(e.target.value))}><option value={0}>Due on receipt</option><option value={15}>Net 15</option><option value={30}>Net 30</option></select></div>
            </div>
            <p style={{ margin: 0 }}>Due <strong>{fmtDate(dueDate)}</strong></p>
          </section>
          <section className="card stack" style={sec}>
            <h2>Payment</h2>
            {cardTooBig ? <p style={{ margin: 0, fontSize: 13.5 }}><strong>Card: not offered.</strong> <span className="muted">The card fee on this invoice would be ≈ {money(cardFee(total))}, over your {money(CARD_FEE_MAX)} limit (invoices over about $17,231).</span></p> : <>
            {tog('allow_card', 'Card (credit or debit)', `Off unless you turn it on. Stripe fee ≈ ${money(cardFee(total))} on this invoice${opts.pass_card_fee ? '' : ', paid by you'}.`)}
            {cardOn && <div style={{ marginLeft: 28 }}>{tog('pass_card_fee', 'Pass the credit card fee to the client', opts.pass_card_fee
              ? `Adds a ${money(cardSurcharge(total))} surcharge (${(cardSurcharge(total) / (total || 1) * 100).toFixed(2)}%, capped at 3%) when they pay by credit card. Debit and prepaid cards are never surcharged: the fee is refunded to them automatically.`
              : 'Credit cards only, capped at 3%. Debit and prepaid cards are refunded the fee automatically, as card rules and Texas law require.')}</div>}</>}
            {tog('allow_ach', 'Bank (ACH)', 'Clears in about 4 business days; drawings release when it clears.')}
            {opts.allow_ach && <div style={{ marginLeft: 28 }}>{tog('pass_ach_fee', 'Pass the ACH fee to the client', `Stripe fee on this invoice ≈ ${money(achFee(total))}${opts.pass_ach_fee ? ' — added to the client’s total' : ' — absorbed by you'}`)}</div>}
            {tog('allow_wire', 'Wire transfer', c.wireReady ? 'Shows your bank’s wire instructions on the invoice page (not in the email). No Stripe fee.' : 'Add your wire instructions in Settings → Firm to offer this.')}
            {tog('allow_zelle', 'Zelle', c.zelleReady ? 'Shows your Zelle email, phone and QR on the invoice page. No fee; mark it paid when it arrives.' : 'Add your Zelle details in Settings → Firm to offer this.')}
            {!cardOn && !opts.allow_ach && !wireOn && !zelleOn && <p style={{ margin: 0, fontSize: 13, color: '#b54708' }}>No online payment — the client can only pay by check.</p>}
            <p className="muted" style={{ margin: 0, fontSize: 12 }}><em>Estimates use Stripe’s standard US rates (cards 2.9% + 30¢; ACH 0.8%, $5 cap). Check your account’s current rates.</em></p>
          </section>
          <section className="card stack" style={sec}>
            <h2>Delivery</h2>
            <div><label className="l" htmlFor="ib-agr">Signed agreement</label>
              <select id="ib-agr" className="input" disabled={locked} value={opts.agreement_mode} onChange={(e) => setOpts({ ...opts, agreement_mode: e.target.value })}>
                <option value="link">Link to it in the portal (recommended)</option><option value="attach">Attach the PDF to the email</option><option value="none">Don’t mention it</option></select>
              {c.agreements.length === 0 && opts.agreement_mode !== 'none' && <small className="muted">No sent or signed agreement on this project yet.</small>}</div>
            {opts.agreement_mode === 'attach' && <p style={{ margin: 0, fontSize: 12, color: '#b54708' }}>A 10-page attachment on every invoice makes the email more likely to land in spam.</p>}
            {tog('reminders', 'Automatic reminders', 'On the due date, then every 7 days until paid (up to 4). Stops when a payment starts.')}
            {tog('hold_drawings', 'Hold this period’s drawings until paid', 'Shown to the client on the invoice and in their portal.')}
          </section>
        </div>
        <div className="stack" style={{ minWidth: 0 }}>
          <div className="row between">
            <div role="group" aria-label="Preview" style={{ display: 'inline-flex', border: '1px solid #b9b4aa', borderRadius: 6, overflow: 'hidden' }}>
              {(['invoice', 'email'] as const).map((v) => <button key={v} aria-pressed={view === v} onClick={() => setView(v)} style={{ minHeight: 36, padding: '0 14px', border: 0, font: '700 14px Arial', cursor: 'pointer', background: view === v ? 'var(--navy)' : '#fff', color: view === v ? '#fff' : 'var(--navy)' }}>{v === 'invoice' ? 'Invoice' : 'Email'}</button>)}
            </div>
            <div className="row">
              <button className="btn secondary" onClick={() => setTab('build')}>‹ Back</button>
              <button className="btn secondary" onClick={() => window.print()}>Print / PDF</button>
              {!locked && <><button className="btn secondary" disabled={busy} onClick={saveDraft}>Save draft</button><button className="btn secondary" disabled={busy} onClick={issueNow} title="Make the invoice live and copy its link to send yourself">Issue &amp; copy link</button><button className="btn" disabled={busy} onClick={send}>{busy ? 'Sending…' : 'Send invoice'}</button></>}
              {locked && inv?.status === 'open' && <button className="btn" disabled={busy} onClick={remind}>{busy ? 'Sending…' : 'Send reminder'}</button>}
            </div>
          </div>
          {issuedLink && <p className="ib-adv" role="status" style={{ margin: 0 }}><strong>Invoice link:</strong> <a href={issuedLink} target="_blank" rel="noreferrer" style={{ wordBreak: 'break-all' }}>{issuedLink}</a></p>}
          {!locked && <p className="muted" style={{ margin: 0, fontSize: 13 }}>“Send invoice” emails each recipient their own link, so you can see who opened and viewed it. “Issue & copy link” makes it live without email, for you to send yourself. The client pays from that page by the methods you allow below.</p>}
          {view === 'invoice' ? (
            <article aria-label="Invoice preview" className="ib-doc">
              <div style={{ display: 'grid', gridTemplateColumns: '150px 1fr 1fr', gap: 24 }}>
                <img src={logoSquare} alt="Abaya Design Studio" width={120} height={120} style={{ display: 'block' }} />
                <div><p className="muted" style={{ margin: '0 0 6px' }}>Bill from</p><p style={{ margin: 0, lineHeight: 1.45 }}><strong>Abaya Design &amp; Studio, LLC</strong><br />215 S Denton Tap Rd, Suite 215<br />Coppell, Texas 75019<br />billing@abayadesignstudio.com</p></div>
                <div><p className="muted" style={{ margin: '0 0 6px' }}>Bill to</p><p style={{ margin: 0, lineHeight: 1.45, whiteSpace: 'pre-line' }}><strong>{c.p.clients?.name ?? '—'}</strong>{c.p.clients?.address ? '\n' + c.p.clients.address : ''}</p></div>
              </div>
              {tpl.title && <p style={{ margin: '18px 0 0', fontSize: 22, fontWeight: 700, letterSpacing: '.01em' }}>{tpl.title}</p>}
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 24, marginTop: 20 }}>
                <div><p className="muted" style={{ margin: '0 0 4px' }}>Project</p><p className="row" style={{ margin: 0, gap: 8 }}><span className="tag" style={{ background: SECTOR_COLOR[c.p.sector ?? ''] ?? '#6b7280' }}>{c.p.number}</span><strong>{c.p.name}</strong></p>{tpl.address && c.p.address && <p className="muted" style={{ margin: '4px 0 0', fontSize: 13 }}>{c.p.address}</p>}</div>
                {tpl.period && <div><p className="muted" style={{ margin: '0 0 4px' }}>{sched ? basis.label : advance ? 'Down payment' : 'Services through'}</p><p style={{ margin: 0 }}><strong>{sched ? `${basis.due || 'Per the Owner–Architect Agreement'}${basis.pct ? ` · ${basis.pct}% of the fee` : ''}` : advance ? `Billed in advance of work${from ? ` starting ${fmtDate(from)}` : ''}` : <>{from ? `${fmtDate(from)} – ` : ''}{fmtDate(to)}</>}</strong></p></div>}
              </div>
              {note && <p style={{ margin: '16px 0 0', whiteSpace: 'pre-line' }}>{note}</p>}
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(5, 1fr)', marginTop: 20, border: '1px solid #d0d5dd', textAlign: 'center' }}>
                {['Invoice #', 'Terms', 'Issue date', 'Due date', tpl.services ? 'Invoice total' : 'This invoice'].map((h) => <div key={h} className="ib-th">{h}</div>)}
                <div style={{ padding: 8, fontWeight: 700 }}>{number}</div><div style={{ padding: 8 }}>{terms ? `Net ${terms}` : 'Due on receipt'}</div><div style={{ padding: 8 }}>{fmtDate(issue)}</div><div style={{ padding: 8 }}>{fmtDate(dueDate)}</div><div className="num" style={{ padding: 8, fontWeight: 700 }}>{money(total)}</div>
              </div>
              {phaseRows.some((r) => r.d !== 0) && <>
                <h2 style={{ margin: '24px 0 6px', fontSize: 16 }}>Architecture Services{advance ? ' — Down Payment' : sched ? ` — ${basis.label}` : ''}</h2>
                <div style={{ display: 'grid', gridTemplateColumns: `minmax(0,2fr) repeat(${1 + nCols}, minmax(0,1fr))` }}>
                  {['Phase', ...(tpl.cols.fee ? ['Fee'] : []), ...(tpl.cols.prev ? ['Billed before'] : []), ...(tpl.cols.pct ? [advance ? 'Billed in advance' : sched ? 'Billed to date' : 'Complete'] : []), 'This invoice'].map((h, i) => <div key={h} className="ib-th" style={{ textAlign: i ? 'right' : 'left' }}>{h}</div>)}
                  {phaseRows.map((r) => [<div key={r.ph.id + 'a'} style={{ padding: r.ph.code === 'AS' ? '8px 10px 8px 26px' : '8px 10px', borderBottom: '1px solid #efefef' }}>{r.ph.code === 'AS' ? <>↳ {phaseLabel(r.ph)} <span className="muted" style={{ fontSize: 12 }}>· Additional service</span></> : phaseLabel(r.ph)}</div>,
                    tpl.cols.fee && <div key={r.ph.id + 'b'} className="num" style={{ padding: '8px 10px', borderBottom: '1px solid #efefef', textAlign: 'right' }}>{money(r.fee)}</div>,
                    tpl.cols.prev && <div key={r.ph.id + 'c'} className="num" style={{ padding: '8px 10px', borderBottom: '1px solid #efefef', textAlign: 'right' }}>{money(r.prev)}</div>,
                    tpl.cols.pct && <div key={r.ph.id + 'd'} className="num" style={{ padding: '8px 10px', borderBottom: '1px solid #efefef', textAlign: 'right' }}>{Math.round(r.pct)}%</div>,
                    <div key={r.ph.id + 'e'} className="num" style={{ padding: '8px 10px', borderBottom: '1px solid #efefef', textAlign: 'right', fontWeight: 700 }}>{money(r.d)}</div>])}
                  <div style={{ padding: '8px 10px', gridColumn: `1 / ${2 + nCols}`, textAlign: 'right', fontWeight: 700 }}>{advance ? 'Down payment' : sched ? basis.label : 'Architecture services'}</div><div className="num" style={{ padding: '8px 10px', textAlign: 'right', fontWeight: 700 }}>{money(fixed)}</div>
                </div></>}
              {hourlyRows.some((r) => r.amt) && <><h2 style={{ margin: '18px 0 6px', fontSize: 16 }}>Hourly Services</h2>
                {hourlyRows.filter((r) => r.amt).map((r) => <div key={r.ph.id} style={{ padding: r.ph.code === 'AS' ? '6px 10px 6px 26px' : '6px 10px', borderBottom: '1px solid #efefef' }}>
                  <div className="row between"><span>{r.ph.code === 'AS' ? '↳ ' : ''}{phaseLabel(r.ph)}{r.ph.code === 'AS' && <span className="muted" style={{ fontSize: 12 }}> · Additional service</span>}</span><span className="num" style={{ fontWeight: 700 }}>{money(r.amt)}</span></div>
                  {tpl.hours === 'detail' && <div className="muted" style={{ fontSize: 12 }}>{r.groups.map((g) => `${g.who} ${g.hrs.toFixed(2).replace(/\.?0+$/, '')} h × ${money(g.rate)}`).join('; ')}</div>}</div>)}</>}
              {exSel.length > 0 && <><h2 style={{ margin: '18px 0 6px', fontSize: 16 }}>Reimbursable Expenses</h2>
                {tpl.expenses === 'total' ? <div className="row between" style={{ padding: '6px 10px', borderBottom: '1px solid #efefef' }}><span>Reimbursable expenses ({exSel.length})</span><span className="num">{money(exBase)}</span></div>
                  : exSel.map((x) => <div key={x.id} className="row between" style={{ padding: '6px 10px', borderBottom: '1px solid #efefef' }}><span>{x.description}</span><span className="num">{money(x.amount)}</span></div>)}
                {exMark > 0 && <div className="row between" style={{ padding: '6px 10px', borderBottom: '1px solid #efefef' }}><span>Service fee, 10% (Agreement §8.2)</span><span className="num">{money(exMark)}</span></div>}</>}
              {tpl.services && items.length > 0 ? <>
                <h2 style={{ margin: '24px 0 6px', fontSize: 16 }}>Services</h2>
                <div style={{ display: 'grid', gridTemplateColumns: 'minmax(0,1fr) 90px 120px 120px' }}>
                  {['Description', 'Quantity', 'Rate', 'Current due'].map((h, n) => <div key={h} className="ib-th" style={{ textAlign: n ? 'right' : 'left' }}>{h}</div>)}
                  {items.map((x, n) => [<div key={n + 'a'} style={{ padding: '8px 10px', borderBottom: '1px solid #efefef' }}>{x.description || ITEM_LABEL[x.kind] || 'Other'}</div>,
                    <div key={n + 'b'} className="num" style={{ padding: '8px 10px', borderBottom: '1px solid #efefef', textAlign: 'right' }}>1</div>,
                    <div key={n + 'c'} className="num" style={{ padding: '8px 10px', borderBottom: '1px solid #efefef', textAlign: 'right' }}>{money(num(x.amount))}</div>,
                    <div key={n + 'd'} className="num" style={{ padding: '8px 10px', borderBottom: '1px solid #efefef', textAlign: 'right' }}>{money(num(x.amount))}</div>])}
                  <div style={{ padding: '10px', gridColumn: '1 / 4', fontWeight: 700, background: '#f4f6f8' }}>Total Services</div><div className="num" style={{ padding: '10px', textAlign: 'right', fontWeight: 700, background: '#f4f6f8' }}>{money(extra)}</div>
                </div></> : null}
              {!tpl.services && (items.length > 0 || (existing.data && existing.data.lines.some((l) => l.kind === 'other') && phaseRows.every((r) => r.d === 0))) && <><h2 style={{ margin: '18px 0 6px', fontSize: 16 }}>Other Items</h2>
                {items.map((x, i) => <div key={i} className="row between" style={{ padding: '6px 10px', borderBottom: '1px solid #efefef' }}><span>{x.description || ITEM_LABEL[x.kind] || 'Other'}</span><span className="num">{money(num(x.amount))}</span></div>)}</>}
              <div className="stack" style={{ margin: '18px 0 0 auto', width: 340, gap: 6 }}>
                {tpl.services ? <><div className="row between"><span>Subtotal</span><span className="num">{money(total)}</span></div>
                  <div className="row between" style={{ paddingTop: 6, borderTop: '1px solid rgb(0 0 0 / .12)', fontSize: 15 }}><strong>Invoice total</strong><strong className="num">{money(total)}</strong></div></>
                  : <div className="row between" style={{ fontSize: 15 }}><strong>This invoice</strong><strong className="num">{money(total)}</strong></div>}
                {opts.show_prior_balance && prior > 0 && <>
                  <div className="row between" style={{ color: '#b42318' }}><span>Unpaid: {c.pastDue.map((x) => x.number).join(', ')} (past due)</span><span className="num">{money(prior)}</span></div>
                  <div className="row between" style={{ paddingTop: 6, borderTop: '2px solid #111', fontSize: 16 }}><strong>Total now due</strong><strong className="num">{money(total + prior)}</strong></div></>}
              </div>
              <div className="row between" style={{ marginTop: 22, padding: '14px 16px', borderRadius: 8, background: '#f4f6f8' }}>
                <p style={{ margin: 0, fontSize: 13 }}>Pay online by {payWays}. Checks payable to <strong>Abaya Design &amp; Studio, LLC</strong>.</p><span className="btn" style={{ minHeight: 38 }}>Pay invoice</span></div>
              {advance && <p className="muted" style={{ margin: '12px 0 0', fontSize: 12 }}>This is a down payment billed before the work is done. It is applied to the phases above, and later invoices bill only the remaining fee for each phase.</p>}
              {sched && <p className="muted" style={{ margin: '12px 0 0', fontSize: 12 }}>{schedNote(basis)}</p>}
              {opts.hold_drawings && <p className="muted" style={{ margin: '12px 0 0', fontSize: 12 }}>Drawings for this billing period are released in your portal once payment clears (Agreement §6.3).</p>}
              {opts.agreement_mode === 'link' && tpl.footAgreement && <p className="muted" style={{ margin: '6px 0 0', fontSize: 12 }}>Your signed Owner–Architect Agreement is available in your client portal.</p>}
              {tpl.footLate && <p className="muted" style={{ margin: '6px 0 0', fontSize: 12 }}>Balances unpaid after the due date accrue a late charge of {c.lateRate}% per month (Agreement §6.5).</p>}
            </article>
          ) : (
            <article aria-label="Email preview" className="card" style={{ overflow: 'hidden' }}>
              <div style={{ padding: '14px 18px', borderBottom: '1px solid var(--line)', display: 'grid', gridTemplateColumns: '70px 1fr', rowGap: 4, fontSize: 13 }}>
                <span className="muted">From</span><span><strong>Abaya Design Studio</strong> &lt;billing@abayadesignstudio.com&gt;</span>
                <span className="muted">To</span><span>{toList.join(', ') || '—'}</span>
                <span className="muted">Cc</span><span>{ccList.join(', ') || '—'}</span>
                <span className="muted">Subject</span><strong>{subject}</strong>
              </div>
              <div style={{ padding: '28px 20px', background: '#f3f1ec' }}>
                <div style={{ maxWidth: 520, margin: '0 auto', background: '#fff', border: '1px solid var(--line)' }}>
                  <div style={{ background: 'var(--navy)', padding: 20, textAlign: 'center', color: '#ede6d6', fontFamily: "'EB Garamond', Georgia, serif", letterSpacing: '.2em', fontSize: 22 }}>ABAYA <span style={{ fontSize: 10 }}>DESIGN STUDIO</span></div>
                  <div style={{ padding: '24px 28px', lineHeight: 1.5 }}>
                    {message.split('\n').map((l, i) => <p key={i} style={{ margin: '0 0 8px' }}>{l}</p>)}
                    <div style={{ margin: '18px 0', padding: 16, border: '1px solid var(--line)', borderRadius: 8, textAlign: 'center' }}>
                      <p className="muted" style={{ margin: 0 }}>Invoice {number} · {c.p.name}</p>
                      <p className="num" style={{ margin: '6px 0 2px', fontSize: 30, fontWeight: 700 }}>{money(total + (opts.show_prior_balance ? prior : 0))}</p>
                      <p className="muted" style={{ margin: 0 }}>Due {fmtDate(dueDate)}</p>
                      <span className="btn" style={{ marginTop: 14 }}>View &amp; pay invoice</span>
                    </div>
                    <p className="muted" style={{ margin: 0, fontSize: 12 }}>Abaya Design &amp; Studio, LLC · 215 S Denton Tap Rd, Suite 215, Coppell, Texas 75019 · abayadesignstudio.com</p>
                  </div>
                </div>
              </div>
            </article>)}
        </div>
      </div>}
    </div>)

}

function defaultMessage(p: Project, sender?: string | null) {
  const first = (sender ?? '').split(' ')[0] || 'Abaya Design Studio'
  return `Hello,\nAttached is our invoice for ${p.name}. You can view and pay it from the link below.\nThank you,\n${first}`
}

function PctInput({ value, disabled, bad, label, onCommit }: { value: number; disabled: boolean; bad: boolean; label: string; onCommit: (v: string) => void }) {
  const [t, setT] = useState(String(value))
  useEffect(() => setT(String(value)), [value])
  return <label style={{ position: 'relative', display: 'block' }}><span className="sr">{label}</span>
    <input className="input num" inputMode="decimal" disabled={disabled} style={{ textAlign: 'right', paddingRight: 26, borderColor: bad ? '#d92d20' : undefined }} value={t}
      onChange={(e) => setT(e.target.value)} onBlur={() => onCommit(t)} onKeyDown={(e) => { if (e.key === 'Enter') (e.target as HTMLInputElement).blur() }} />
    <span aria-hidden="true" className="muted" style={{ position: 'absolute', right: 10, top: 12 }}>%</span></label>
}

/** Phase name shown the same way as on the project page: code + name; additional services inset under their phase. */
function PhaseName({ ph }: { ph: Phase }) {
  if (ph.code === 'AS') return <span style={{ paddingLeft: 14, display: 'inline-block' }}><span className="muted">↳ </span><strong>AS</strong> <span className="muted">{phaseLabel(ph)}</span>
    <span className="muted" style={{ display: 'block', fontSize: 12 }}>Additional service</span></span>
  if (ph.code === 'CU') return <span><strong>{ph.name || 'Custom phase'}</strong> <span className="muted">· custom</span></span>
  return <span><strong>{ph.code}</strong> <span className="muted">{phaseLabel(ph)}</span></span>
}
