// "Ask Claude" for staff: questions about the portal's data, answered by Claude with read-only tools.
// POST with a staff member's JWT: { messages: [{ role: 'user'|'assistant', content: string }] } → { answer: string, steps: number }
// GET → { configured: boolean } (no data).
// Every read goes through PostgREST with the caller's own JWT, so row-level security applies exactly as in the app,
// and only the tables/columns listed in ALLOW can be read (no tokens, bank details, signature images or agreement text).
// Secrets: ANTHROPIC_API_KEY (required), ANTHROPIC_MODEL (optional, default claude-sonnet-5-5).
import { createClient } from 'npm:@supabase/supabase-js@2'
import { json, CORS, staffCaller } from './mail.ts'

// accept the usual names for the key; the first one set wins
const KEY_NAMES = ['ANTHROPIC_API_KEY', 'CLAUDE_API_KEY', 'ANTHROPIC_KEY', 'CLAUDE_KEY']
const KEY = KEY_NAMES.map((n) => Deno.env.get(n) ?? '').find(Boolean) ?? ''
const MODEL = Deno.env.get('ANTHROPIC_MODEL') ?? 'claude-sonnet-5-5'
const URL_ = Deno.env.get('SUPABASE_URL')!
const ANON = Deno.env.get('SUPABASE_ANON_KEY')!

const ALLOW: Record<string, string> = {
  projects: 'id, number, name, client_id, category, categories, sector, status, address, next_milestone, outside_firm, created_at',
  clients: 'id, name, billing_email, phone, address',
  client_contacts: 'id, client_id, name, email, phone, receives_invoices, receives_updates',
  contacts: 'id, name, company, trade, email, phone, notes',
  project_contacts: 'id, project_id, contact_id, trade, show_to_client',
  phases: 'id, project_id, code, name, fee, fee_pct, status, start_date, end_date, billing, meetings_included, sort',
  phase_allocations: 'phase_id, profile_id, hours',
  project_members: 'project_id, profile_id, role_label, bill_rate',
  project_consultants: 'id, project_id, phase_id, name, discipline, fee, billed, markup_pct',
  profiles: 'id, full_name, email, initials, title, role, bill_rate, util_target',
  time_entries: 'id, profile_id, project_id, phase_id, work_date, minutes, role_label, activity, note, billable, bill_rate, invoice_id, source',
  timers: 'profile_id, project_id, phase_id, activity, note, started_at, paused_at, banked_seconds',
  invoices: 'id, number, project_id, client_id, status, period_start, period_end, issue_date, due_date, terms_days, subtotal, total, amount_paid, sent_at, paid_at, payment_method, reminders_sent, last_reminder_at, billing_basis, note',
  invoice_lines: 'id, invoice_id, kind, phase_id, description, pct_to_date, amount, sort',
  invoice_events: 'id, invoice_id, kind, recipient, detail, at',
  expenses: 'id, project_id, phase_id, description, amount, spent_on, reimbursable, planned, invoice_id, created_by',
  company_bills: 'id, name, category, amount, due_on, paid_on, recurring_monthly, note',
  bill_budgets: 'month, category, amount',
  agreements: 'id, project_id, client_id, title, status, total_fee, sent_at, signed_at, paper_signer, created_at, updated_at',
  agreement_notes: 'id, agreement_id, body, created_by, created_at',
  fee_changes: 'id, project_id, number, title, reason, total_from, total_to, status, sent_at, signed_at, lines',
  fee_estimates: 'id, name, project_id, hourly_fee, sf_fee, pct_fee, median_fee, created_at',
  service_requests: 'id, project_id, phase_id, description, status, quote, billing, created_at',
  contract_items: 'id, project_id, phase_id, title, status',
  meetings: 'id, project_id, phase_id, held_on, title',
  milestones: 'id, project_id, phase_id, title, date, done',
  deliverables: 'id, project_id, phase_id, title, assignee, due_date, status',
  tasks: 'id, title, notes, assignee, created_by, due_on, due_time, project_id, done_at',
  calendar_events: 'id, profile_id, project_id, title, starts_on, ends_on, start_time',
  drawings: 'id, project_id, phase_id, title, sheet_count, issued_on',
  updates: 'id, project_id, author, kind, title, body, visible_to_client, created_at',
  trips: 'id, profile_id, project_id, started_at, ended_at, miles, expense_id',
  billing_rates: 'id, role, level, rate',
}
const cols = (t: string) => new Set(ALLOW[t].split(',').map((c) => c.trim()))
const SCHEMA = Object.entries(ALLOW).map(([t, c]) => `${t}(${c})`).join('\n')

/** Check a PostgREST select: plain allowed columns, "*" (expanded), and one level of embeds like client:clients(name). */
function checkSelect(table: string, sel: string): string {
  const out: string[] = []
  let depth = 0, cur = ''
  const parts: string[] = []
  for (const ch of sel) { if (ch === '(') depth++; if (ch === ')') depth--; if (ch === ',' && depth === 0) { parts.push(cur); cur = '' } else cur += ch }
  if (cur.trim()) parts.push(cur)
  for (let p of parts) {
    p = p.trim(); if (!p) continue
    if (p === '*') { out.push(ALLOW[table]); continue }
    const m = p.match(/^(?:([a-z_]+):)?([a-z_]+)(?:!([a-z_]+))?\(([^()]*)\)$/)
    if (m) {
      const [, alias, t, hint, inner] = m
      if (!ALLOW[t]) throw new Error(`Table ${t} isn't available.`)
      const ok = cols(t)
      const ic = inner.split(',').map((x) => x.trim()).filter(Boolean).flatMap((c) => (c === '*' ? [...ok] : [c]))
      for (const c of ic) if (!ok.has(c)) throw new Error(`Column ${t}.${c} isn't available.`)
      out.push(`${alias ? alias + ':' : ''}${t}${hint ? '!' + hint : ''}(${ic.join(',')})`); continue
    }
    const c = p.replace(/::\w+$/, '')
    if (!cols(table).has(c)) throw new Error(`Column ${table}.${c} isn't available. Available: ${ALLOW[table]}`)
    out.push(p)
  }
  return out.join(',')
}

type Filter = { col: string; op: string; value?: unknown }
// deno-lint-ignore no-explicit-any
function applyFilters(q: any, table: string, filters: Filter[] = []) {
  const ok = cols(table)
  for (const f of filters.slice(0, 12)) {
    if (!ok.has(f.col)) throw new Error(`Can't filter on ${table}.${f.col}.`)
    const v = f.value
    switch (f.op) {
      case 'eq': case 'neq': case 'gt': case 'gte': case 'lt': case 'lte': q = q[f.op](f.col, v); break
      case 'ilike': q = q.ilike(f.col, String(v)); break
      case 'in': q = q.in(f.col, Array.isArray(v) ? v : [v]); break
      case 'is_null': q = q.is(f.col, null); break
      case 'not_null': q = q.not(f.col, 'is', null); break
      default: throw new Error(`Unknown filter op ${f.op}.`)
    }
  }
  return q
}

const TOOLS = [
  { name: 'query', description: 'Read rows from one table (read-only, max 200 rows). Use embeds for related names, e.g. select "number,name,client:clients(name)" on projects, or "minutes,work_date,project:projects(number,name)" on time_entries. For totals over many rows use aggregate instead.',
    input_schema: { type: 'object', properties: {
      table: { type: 'string', enum: Object.keys(ALLOW) }, select: { type: 'string' },
      filters: { type: 'array', items: { type: 'object', properties: { col: { type: 'string' }, op: { type: 'string', enum: ['eq', 'neq', 'gt', 'gte', 'lt', 'lte', 'ilike', 'in', 'is_null', 'not_null'] }, value: {} }, required: ['col', 'op'] } },
      order: { type: 'string', description: 'column, optionally followed by " desc"' }, limit: { type: 'integer' } }, required: ['table', 'select'] } },
  { name: 'aggregate', description: 'Sum and count a numeric column over ALL matching rows (no row limit), optionally grouped by one or two columns. Use for hours (time_entries.minutes; divide by 60), invoice totals, expenses, fees. Returns groups sorted by sum desc.',
    input_schema: { type: 'object', properties: {
      table: { type: 'string', enum: Object.keys(ALLOW) }, sum: { type: 'string', description: 'numeric column to sum' },
      group_by: { type: 'array', items: { type: 'string' }, description: 'up to 2 columns; a date column can be grouped by month as "<col>:month"' },
      filters: { type: 'array', items: { type: 'object', properties: { col: { type: 'string' }, op: { type: 'string' }, value: {} }, required: ['col', 'op'] } } }, required: ['table', 'sum'] } },
]

// deno-lint-ignore no-explicit-any
async function runTool(db: any, name: string, input: any): Promise<unknown> {
  const table = String(input.table ?? '')
  if (!ALLOW[table]) throw new Error(`Table ${table} isn't available.`)
  if (name === 'query') {
    let q = db.from(table).select(checkSelect(table, String(input.select || '*')))
    q = applyFilters(q, table, input.filters)
    if (input.order) { const [c, d] = String(input.order).trim().split(/\s+/); if (!cols(table).has(c)) throw new Error(`Can't order by ${c}.`); q = q.order(c, { ascending: d?.toLowerCase() !== 'desc' }) }
    q = q.limit(Math.min(Math.max(Number(input.limit) || 50, 1), 200))
    const { data, error } = await q
    if (error) throw new Error(error.message)
    return { rows: data, count: data.length }
  }
  if (name === 'aggregate') {
    const sum = String(input.sum); const ok = cols(table)
    if (!ok.has(sum)) throw new Error(`Can't sum ${table}.${sum}.`)
    const groups = ((input.group_by ?? []) as string[]).slice(0, 2).map((g) => { const [c, by] = g.split(':'); if (!ok.has(c)) throw new Error(`Can't group by ${c}.`); return { c, month: by === 'month' } })
    const sel = [...new Set([sum, ...groups.map((g) => g.c)])].join(',')
    const acc = new Map<string, { group: Record<string, unknown>; sum: number; count: number }>()
    let rows = 0
    for (let off = 0; off < 50000; off += 1000) {
      let q = db.from(table).select(sel).range(off, off + 999)
      q = applyFilters(q, table, input.filters)
      const { data, error } = await q
      if (error) throw new Error(error.message)
      for (const r of data) {
        const g: Record<string, unknown> = {}
        for (const x of groups) g[x.month ? `${x.c}_month` : x.c] = x.month && r[x.c] ? String(r[x.c]).slice(0, 7) : r[x.c]
        const k = JSON.stringify(g)
        const a = acc.get(k) ?? { group: g, sum: 0, count: 0 }
        a.sum += Number(r[sum]) || 0; a.count++; acc.set(k, a)
      }
      rows += data.length
      if (data.length < 1000) break
    }
    const out = [...acc.values()].sort((a, b) => b.sum - a.sum).map((a) => ({ ...a.group, sum: Math.round(a.sum * 100) / 100, count: a.count }))
    return { groups: out.slice(0, 300), total: Math.round(out.reduce((t, a) => t + a.sum, 0) * 100) / 100, rows, truncated_groups: out.length > 300 }
  }
  throw new Error('Unknown tool')
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method === 'GET') { // names only, never values: which secret names look like a Claude key
    let names: string[] = []
    try { names = Object.keys(Deno.env.toObject()).filter((n) => /ANTHROP|CLAUDE/i.test(n)) } catch { /* env listing not allowed */ }
    return json({ configured: !!KEY, keyNames: names })
  }
  if (req.method !== 'POST') return json({ error: 'POST only' }, 405)
  const me = await staffCaller(req)
  if (!me) return json({ error: 'Forbidden' }, 403)
  if (!KEY) return json({ error: 'Ask Claude isn’t set up yet: add the ANTHROPIC_API_KEY secret in Supabase.', code: 'not_configured' }, 503)
  // deno-lint-ignore no-explicit-any
  let b: any = {}
  try { b = await req.json() } catch { /* empty */ }
  const history = (Array.isArray(b.messages) ? b.messages : []).filter((m: { role?: string; content?: unknown }) => (m.role === 'user' || m.role === 'assistant') && typeof m.content === 'string' && m.content.trim())
    .slice(-20).map((m: { role: string; content: string }) => ({ role: m.role, content: m.content.slice(0, 8000) }))
  if (!history.length || history[history.length - 1].role !== 'user') return json({ error: 'Ask a question.' }, 400)

  const db = createClient(URL_, ANON, { global: { headers: { Authorization: req.headers.get('Authorization')! } }, auth: { persistSession: false } })
  const { data: prof } = await db.from('profiles').select('full_name, role').eq('id', me).maybeSingle()
  const today = new Date().toLocaleDateString('en-CA', { timeZone: 'America/Chicago' })
  const system = `You answer questions for ${prof?.full_name ?? 'a staff member'} (${prof?.role}, profile id ${me}) of Abaya Design Studio, a family-owned architecture firm in Texas, using the firm's portal data. Today is ${today} (America/Chicago).

Use the tools to look things up; never guess numbers. You can only read, never change anything; if asked to change data, say where in the portal to do it. "I", "me" and "my" mean profile id ${me}. Find projects by number (e.g. 2610A, VDRC) or name with ilike '%…%'.

Facts about the data:
- time_entries.minutes are minutes: report hours (minutes/60) to one decimal. Overhead time is on the project numbered OH.
- Phase codes: CE conceptual/exploratory, SD schematic design, DD design development, CD construction documents, BN bidding & negotiation, PM permitting, CA construction administration, AS additional services, CU custom.
- projects.category / categories: S shell, FO interior finish-out, CON consultation. projects.sector: commercial, residential, medical, consultation, civic, internal.
- invoices.status: draft, sent/open, paid, void, uncollectible (check actual values). Balance due = total − amount_paid.
- agreements.status: draft, sent (out for signature), signed, void. Fees on phases.fee; a project's fee is the sum of its phases' fees (excluding AS unless asked).
- project_consultants: client pays fee × (1 + markup_pct/100).
- Money is US dollars.

Answer briefly for a phone screen: lead with the answer, then at most a few short lines or a short list. Use **bold** for key figures. When you mention a project you looked up, you may link it as [2610A](#/projects/<id>). Say plainly when the data doesn't contain the answer.

Readable tables and columns:
${SCHEMA}`

  // deno-lint-ignore no-explicit-any
  const messages: any[] = history
  for (let step = 0; step < 10; step++) {
    const r = await fetch('https://api.anthropic.com/v1/messages', {
      method: 'POST',
      headers: { 'x-api-key': KEY, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
      body: JSON.stringify({ model: MODEL, max_tokens: 2000, system, tools: TOOLS, messages }),
    })
    // deno-lint-ignore no-explicit-any
    const d: any = await r.json().catch(() => ({}))
    if (!r.ok) return json({ error: d?.error?.message ?? 'Claude didn’t answer.' }, 502)
    messages.push({ role: 'assistant', content: d.content })
    // deno-lint-ignore no-explicit-any
    const uses = (d.content ?? []).filter((c: any) => c.type === 'tool_use')
    if (d.stop_reason !== 'tool_use' || !uses.length) {
      // deno-lint-ignore no-explicit-any
      const answer = (d.content ?? []).filter((c: any) => c.type === 'text').map((c: any) => c.text).join('\n').trim()
      return json({ answer: answer || 'I couldn’t find an answer.', steps: step })
    }
    const results = []
    for (const u of uses) {
      try { results.push({ type: 'tool_result', tool_use_id: u.id, content: JSON.stringify(await runTool(db, u.name, u.input)).slice(0, 60000) }) }
      catch (e) { results.push({ type: 'tool_result', tool_use_id: u.id, is_error: true, content: e instanceof Error ? e.message : String(e) }) }
    }
    messages.push({ role: 'user', content: results })
  }
  return json({ answer: 'That took too many lookups. Try a narrower question.', steps: 10 })
})
