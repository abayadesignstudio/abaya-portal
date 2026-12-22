import { reloadRates } from '../lib/roles'
import { useEffect, useState } from 'react'
import Account, { PhotoSection, NameSection, PasswordSection, GoogleSection } from '../pages/Account'
import { useInPhoneApp } from '../lib/phoneApp'
import PersonalCalendars from '../pages/PersonalCalendars'
import { TwoFactorSection } from '../pages/TwoFactor'
import { Link, Navigate, useParams } from 'react-router-dom'
import { Card, PageHeader } from '../components/Page'
import { supabase, money } from '../lib/supabase'
import { useAuth } from '../lib/auth'
import { useLoad, must } from '../lib/useQuery'
import { useRates, type Rate } from './budget/BudgetTab'
import './admin.css'
import RowMenu from '../components/RowMenu'
import QrCode from '../components/QrCode'
import InvoiceTemplates from './InvoiceTemplates'
import { TYPE_OPTIONS, setAgreementTypesCache, type AgreementType } from './TypePicker'

type FS = { consultant_multiplier: number; digest_time: string; digest_enabled: boolean; reminder_days: number[]; late_rate_monthly: number; firm_name: string | null; address: string | null; phone: string | null; billing_email: string | null; check_payee: string | null
  wire_bank_name: string | null; wire_bank_address: string | null; wire_account_name: string | null; wire_routing: string | null; wire_account: string | null; wire_swift: string | null; wire_notes: string | null
  zelle_name: string | null; zelle_email: string | null; zelle_phone: string | null; zelle_qr: string | null }
type Person = { id: string; email: string; full_name: string | null; initials: string | null; title: string | null; role: 'admin' | 'staff' | 'client' | 'none'; util_target: number | null; bill_rate: number | null; rate_id?: string | null; color?: string | null }
type Invite = { email: string; role: string; full_name: string | null; created_at: string }

/** Settings sections, in menu order. Admin-only sections are left out of the menu for staff, as before. */
const SECTIONS: { key: string; label: string; group: 'You' | 'Firm'; admin?: boolean }[] = [
  { key: 'account', label: 'My account', group: 'You' },
  { key: 'security', label: 'Security', group: 'You' },
  { key: 'calendars', label: 'Calendars', group: 'You' },
  { key: 'firm', label: 'Firm', group: 'Firm' },
  { key: 'payments', label: 'Online payments', group: 'Firm', admin: true },
  { key: 'invoice-templates', label: 'Invoice templates', group: 'Firm', admin: true },
  { key: 'agreement-types', label: 'Agreement types', group: 'Firm', admin: true },
  { key: 'rates', label: 'Billable rates', group: 'Firm', admin: true },
  { key: 'people', label: 'People', group: 'Firm', admin: true },
]

/** Settings: a side menu of sections; the open one is in the URL (#/settings/firm) so links and Back work. */
export default function Settings() {
  const { profile } = useAuth()
  const admin = profile?.role === 'admin'
  const { section } = useParams()
  const phone = useInPhoneApp()
  const list = SECTIONS.filter((s) => admin || !s.admin)
  // the phone app keeps its one long page of settings
  if (phone) return (
    <div className="stack">
      <h1>Settings</h1>
      <div className="set-grid">
        <div className="stack" style={{ minWidth: 0 }}>
          <h2 className="set-h">My profile</h2>
          <Account embedded />
        </div>
        <div className="stack" style={{ minWidth: 0 }}>
          <h2 className="set-h">Firm · set by admins</h2>
          {admin ? <>
            <FirmSettings admin />
            <OnlinePayments />
            <InvoiceTemplates />
            <AgreementTypes />
            <BillableRates />
            <People me={profile!.id} />
          </> : <p className="card pad muted" style={{ margin: 0 }}>The firm details, online payments, billable rates and people are set by an admin.</p>}
        </div>
      </div>
    </div>
  )
  const cur = list.find((s) => s.key === section)
  if (!cur) return <Navigate to="/settings/account" replace />
  return (
    <>
      <PageHeader title="Settings" />
      <div className={'set-lay' + (cur.key === 'people' || cur.key === 'rates' ? ' wide' : '')}>
        <nav className="set-nav" aria-label="Settings sections">
          {(['You', 'Firm'] as const).map((g) => <div key={g}>
            <h2>{g === 'You' ? 'Your profile' : 'Firm · set by admins'}</h2>
            <ul>{list.filter((s) => s.group === g).map((s) => <li key={s.key}>
              <Link to={'/settings/' + s.key} aria-current={s.key === cur.key ? 'page' : undefined}>{s.label}</Link></li>)}</ul>
          </div>)}
        </nav>
        <div className="set-body">
          {cur.key === 'account' && <><PhotoSection /><NameSection /><PasswordSection /></>}
          {cur.key === 'security' && <TwoFactorSection />}
          {cur.key === 'calendars' && <><GoogleSection /><PersonalCalendars /></>}
          {cur.key === 'firm' && (admin ? <FirmSettings admin /> : <p className="card pad muted" style={{ margin: 0 }}>The firm details, online payments, billable rates and people are set by an admin.</p>)}
          {admin && <>
            {cur.key === 'payments' && <OnlinePayments />}
            {cur.key === 'invoice-templates' && <InvoiceTemplates />}
            {cur.key === 'agreement-types' && <AgreementTypes />}
            {cur.key === 'rates' && <BillableRates />}
            {cur.key === 'people' && <People me={profile!.id} />}
          </>}
        </div>
      </div>
    </>
  )
}

/** Firm rate table: roles and their rate levels. Project team members pick a role, then one of its rates. */
function BillableRates() {
  const rates = useRates()
  const [f, setF] = useState({ role: '', level: '', rate: '' })
  const [err, setErr] = useState(''); const [msg, setMsg] = useState('')
  const list = rates.data ?? []
  const roles = [...new Set(list.map((r) => r.role))]
  const run = async (fn: () => Promise<void>, ok: string) => { try { await fn(); setErr(''); setMsg(ok); rates.reload(); reloadRates() } catch (e) { setMsg(''); setErr(e instanceof Error ? e.message : String(e)) } }
  const add = (e: React.FormEvent) => {
    e.preventDefault()
    const role = f.role.trim(), rate = parseFloat(f.rate.replace(/[$,]/g, ''))
    if (!role || !(rate >= 0)) return setErr('Enter a role and a rate.')
    const sameRole = list.filter((r) => r.role === role)
    const level = f.level.trim() || `${role} ${sameRole.length + 1}`
    const sort = sameRole.length ? Math.max(...sameRole.map((r) => r.sort)) : (list.length ? Math.max(...list.map((r) => r.sort)) + 10 : 10)
    run(async () => { must(await supabase.from('billing_rates').insert({ role, level, rate, sort })); setF({ role: '', level: '', rate: '' }) }, `Added ${level}.`)
  }
  // changing a level's rate also updates the project team members who use that level
  const setRate = (r: Rate, v: string) => { const rate = parseFloat(v.replace(/[$,]/g, '')); if (!(rate >= 0) || rate === Number(r.rate)) return
    run(async () => { must(await supabase.from('billing_rates').update({ rate }).eq('id', r.id)); must(await supabase.from('project_members').update({ bill_rate: rate }).eq('rate_id', r.id)) }, `${r.level} is now $${rate.toFixed(2)}/hr, including on projects that use it.`) }
  const setLevel = (r: Rate, v: string) => { const level = v.trim(); if (!level || level === r.level) return
    run(async () => { must(await supabase.from('billing_rates').update({ level }).eq('id', r.id)) }, 'Renamed.') }
  const remove = (r: Rate) => { if (!window.confirm(`Remove ${r.level}? People on projects keep their current rate.`)) return
    run(async () => { must(await supabase.from('billing_rates').delete().eq('id', r.id)) }, `Removed ${r.level}.`) }
  return (
    <section className="card pad stack" aria-labelledby="br-h">
      <h2 id="br-h" style={{ margin: 0 }}>Billable rates</h2>
      <p className="muted" style={{ margin: 0 }}>Each role has one or more rate levels. On a project’s team, you pick a person’s role and then one of that role’s rates, so the two always match. Changing a rate here updates everyone on projects at that level.</p>
      {rates.error && <p className="err">{rates.error}</p>}
      <div className="br-grid">
        {roles.map((role) => <div key={role} className="br-role">
          <strong>{role}</strong>
          {list.filter((r) => r.role === role).map((r) => <div key={r.id} className="br-line">
            <input className="input" aria-label={`Name of ${r.level}`} defaultValue={r.level} onBlur={(e) => setLevel(r, e.target.value)} />
            <span className="br-money"><span aria-hidden="true">$</span><input className="input num" aria-label={`Rate for ${r.level}`} inputMode="decimal" defaultValue={Number(r.rate).toFixed(2)}
              onBlur={(e) => setRate(r, e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') (e.target as HTMLInputElement).blur() }} /><span className="muted">/hr</span></span>
            <RowMenu label={`Actions for ${r.level}`} items={[{ label: 'Delete', danger: true, onSelect: () => remove(r) }]} />
          </div>)}
        </div>)}
      </div>
      <form onSubmit={add} className="row" style={{ alignItems: 'flex-end', gap: 8 }}>
        <div><label className="l" htmlFor="br-r">Role</label><input id="br-r" className="input" list="br-roles" placeholder="e.g. Principal" value={f.role} onChange={(e) => setF({ ...f, role: e.target.value })} />
          <datalist id="br-roles">{roles.map((r) => <option key={r} value={r} />)}</datalist></div>
        <div><label className="l" htmlFor="br-l">Level name (optional)</label><input id="br-l" className="input" placeholder={f.role ? `${f.role} ${list.filter((r) => r.role === f.role.trim()).length + 1}` : 'e.g. Principal 2'} value={f.level} onChange={(e) => setF({ ...f, level: e.target.value })} /></div>
        <div style={{ width: 140 }}><label className="l" htmlFor="br-rate">Rate ($/hr)</label><input id="br-rate" className="input num" inputMode="decimal" value={f.rate} onChange={(e) => setF({ ...f, rate: e.target.value })} /></div>
        <button className="btn secondary">+ Add rate</button>
      </form>
      {err && <p className="err" role="alert" style={{ margin: 0 }}>{err}</p>}{msg && <p className="ok" role="status" style={{ margin: 0 }}>{msg}</p>}
    </section>
  )
}

/** Stripe connection status for online invoice payments (the keys themselves live only in Supabase secrets). */
function OnlinePayments() {
  const [st, setSt] = useState<{ configured: boolean; webhook: boolean; mode: string | null } | null>(null)
  useEffect(() => {
    fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/invoice-pay`, { headers: { apikey: import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string } })
      .then((r) => r.json()).then(setSt).catch(() => setSt({ configured: false, webhook: false, mode: null }))
  }, [])
  const ready = st?.configured && st.webhook
  const badge = st && <span className="status" style={{ color: '#fff', background: ready ? (st.mode === 'test' ? '#b54708' : '#0e7c66') : '#667085' }}>
    {ready ? (st.mode === 'test' ? 'Connected · test mode' : 'Connected') : st.configured ? 'Almost there' : 'Not connected'}</span>
  return (
    <Card id="op" title="Online payments" meta={badge} actions={<a className="btn secondary small" href="https://dashboard.stripe.com/" target="_blank" rel="noreferrer">View Stripe dashboard</a>}>
      <p className="muted" style={{ margin: 0 }}>Clients pay invoices by bank (ACH) or card through Stripe; card isn’t offered when its fee would top $500. Wire instructions are set under Firm. Payments are recorded on the invoice automatically, and you get a notification. Each invoice’s payment options and fee pass-through are set in the invoice builder.</p>
      {st && !ready && <p style={{ margin: 0, fontSize: 14 }}>{st.configured
        ? <>Stripe is connected, but the webhook isn’t: add <code>STRIPE_WEBHOOK_SECRET</code> so payments mark invoices paid.</>
        : <>Add your Stripe keys to switch this on (steps in the “stripe-payments-setup” project doc). Until then, invoices show “Pay online — coming soon”.</>}</p>}
    </Card>
  )
}

function FirmSettings({ admin }: { admin: boolean }) {
  const { data, error } = useLoad(async () => must(await supabase.from('firm_settings').select('consultant_multiplier, digest_time, digest_enabled, reminder_days, late_rate_monthly, firm_name, address, phone, billing_email, check_payee, wire_bank_name, wire_bank_address, wire_account_name, wire_routing, wire_account, wire_swift, wire_notes, zelle_name, zelle_email, zelle_phone, zelle_qr').eq('id', 1).single()) as FS)
  const [f, setF] = useState<FS & { days: string } | null>(null)
  const [msg, setMsg] = useState(''); const [err, setErr] = useState('')
  useEffect(() => { if (data) setF({ ...data, digest_time: data.digest_time.slice(0, 5), days: data.reminder_days.join(', ') }) }, [data])
  if (error) return <p className="err" role="alert">{error}</p>
  if (!f) return <p className="muted">Loading…</p>
  const save = async (e: React.FormEvent) => {
    e.preventDefault(); setMsg(''); setErr('')
    const days = f.days.split(/[,\s]+/).filter(Boolean).map(Number)
    if (days.some((d) => !Number.isInteger(d) || d < 0 || d > 365)) return setErr('Reminder days must be whole numbers from 0 to 365, separated by commas.')
    const rate = Number(f.late_rate_monthly); if (!(rate >= 0 && rate <= 10)) return setErr('Late rate must be between 0 and 10 percent.')
    const cm = Number(f.consultant_multiplier); if (!(cm >= 1 && cm <= 5)) return setErr('The consultant multiplier must be between 1 and 5 (e.g. 1.15).')
    const t = (s: string | null) => (s ?? '').trim() || null
    if (f.wire_routing?.trim() && !/^\d{9}$/.test(f.wire_routing.trim())) return setErr('The wire routing number must be 9 digits.')
    if (f.zelle_qr?.trim() && !/^https:\/\/enroll\.zellepay\.com\//.test(f.zelle_qr.trim())) return setErr('The Zelle QR link must start with https://enroll.zellepay.com/ — it’s the link inside the QR code your bank gives you.')
    const r = await supabase.from('firm_settings').update({ digest_time: f.digest_time, digest_enabled: f.digest_enabled, reminder_days: [...new Set(days)].sort((a, b) => a - b), late_rate_monthly: rate, consultant_multiplier: cm,
      firm_name: t(f.firm_name), address: t(f.address), phone: t(f.phone), billing_email: t(f.billing_email), check_payee: t(f.check_payee),
      wire_bank_name: t(f.wire_bank_name), wire_bank_address: t(f.wire_bank_address), wire_account_name: t(f.wire_account_name), wire_routing: t(f.wire_routing), wire_account: t(f.wire_account), wire_swift: t(f.wire_swift), wire_notes: t(f.wire_notes),
      zelle_name: t(f.zelle_name), zelle_email: t(f.zelle_email), zelle_phone: t(f.zelle_phone), zelle_qr: t(f.zelle_qr) }).eq('id', 1)
    if (r.error) setErr(r.error.message); else setMsg('Saved.')
  }
  const dis = !admin
  return (
    <form onSubmit={save} className="card pad stack">
      <h2>Firm</h2>
      <fieldset disabled={dis} style={{ border: 0, padding: 0, margin: 0 }} className="stack">
        <div className="formgrid">
          <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-fn">Firm name (on invoices and emails)</label><input id="s-fn" className="input" value={f.firm_name ?? ''} onChange={(e) => setF({ ...f, firm_name: e.target.value })} placeholder="Abaya Design Studio" /></div>
          <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-ad">Address</label><input id="s-ad" className="input" value={f.address ?? ''} onChange={(e) => setF({ ...f, address: e.target.value })} /></div>
          <div><label className="l" htmlFor="s-ph">Phone</label><input id="s-ph" type="tel" className="input" value={f.phone ?? ''} onChange={(e) => setF({ ...f, phone: e.target.value })} /></div>
          <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-be">Billing email (replies go here)</label><input id="s-be" type="email" className="input" value={f.billing_email ?? ''} onChange={(e) => setF({ ...f, billing_email: e.target.value })} /></div>
          <div><label className="l" htmlFor="s-cp">Make checks payable to</label><input id="s-cp" className="input" value={f.check_payee ?? ''} onChange={(e) => setF({ ...f, check_payee: e.target.value })} /></div>
        </div>
        <h3 style={{ margin: '8px 0 0' }}>Wire transfer instructions</h3>
        <p className="muted" style={{ margin: 0, fontSize: 13 }}>Shown on the client’s invoice page when they choose “Pay by wire” — never in the invoice email. Leave the routing or account number blank to hide the wire option.</p>
        <div className="formgrid">
          <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-wb">Bank name</label><input id="s-wb" className="input" autoComplete="off" value={f.wire_bank_name ?? ''} onChange={(e) => setF({ ...f, wire_bank_name: e.target.value })} /></div>
          <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-wba">Bank address</label><input id="s-wba" className="input" autoComplete="off" value={f.wire_bank_address ?? ''} onChange={(e) => setF({ ...f, wire_bank_address: e.target.value })} /></div>
          <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-wn">Account name (beneficiary)</label><input id="s-wn" className="input" autoComplete="off" value={f.wire_account_name ?? ''} onChange={(e) => setF({ ...f, wire_account_name: e.target.value })} placeholder="Abaya Design &amp; Studio, LLC" /></div>
          <div><label className="l" htmlFor="s-wr">Wire routing number (ABA)</label><input id="s-wr" className="input num" inputMode="numeric" autoComplete="off" value={f.wire_routing ?? ''} onChange={(e) => setF({ ...f, wire_routing: e.target.value })} /></div>
          <div><label className="l" htmlFor="s-wa">Account number</label><input id="s-wa" className="input num" inputMode="numeric" autoComplete="off" value={f.wire_account ?? ''} onChange={(e) => setF({ ...f, wire_account: e.target.value })} /></div>
          <div><label className="l" htmlFor="s-ws">SWIFT code (international, optional)</label><input id="s-ws" className="input" autoComplete="off" value={f.wire_swift ?? ''} onChange={(e) => setF({ ...f, wire_swift: e.target.value })} /></div>
          <div style={{ gridColumn: 'span 3' }}><label className="l" htmlFor="s-wo">Other instructions (optional)</label><input id="s-wo" className="input" value={f.wire_notes ?? ''} onChange={(e) => setF({ ...f, wire_notes: e.target.value })} placeholder="e.g. Include the invoice number in the wire memo." /></div>
        </div>
        <h3 style={{ margin: '8px 0 0' }}>Zelle</h3>
        <p className="muted" style={{ margin: 0, fontSize: 13 }}>Shown on the client’s invoice page when they choose “Pay with Zelle.” No fee; you mark the invoice paid when the money arrives. Leave the email and phone blank to hide Zelle.</p>
        <div className="row" style={{ alignItems: 'flex-start', gap: 16 }}>
          <div className="formgrid" style={{ flex: 1 }}>
            <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-zn">Name clients will see in Zelle</label><input id="s-zn" className="input" value={f.zelle_name ?? ''} onChange={(e) => setF({ ...f, zelle_name: e.target.value })} placeholder="Abaya Design & Studio LLC" /></div>
            <div><label className="l" htmlFor="s-ze">Zelle email</label><input id="s-ze" type="email" className="input" value={f.zelle_email ?? ''} onChange={(e) => setF({ ...f, zelle_email: e.target.value })} /></div>
            <div><label className="l" htmlFor="s-zp">Zelle phone</label><input id="s-zp" type="tel" className="input" value={f.zelle_phone ?? ''} onChange={(e) => setF({ ...f, zelle_phone: e.target.value })} /></div>
            <div style={{ gridColumn: 'span 3' }}><label className="l" htmlFor="s-zq">QR code link (optional)</label><input id="s-zq" className="input" value={f.zelle_qr ?? ''} onChange={(e) => setF({ ...f, zelle_qr: e.target.value })} placeholder="https://enroll.zellepay.com/qr-codes?data=…" /></div>
          </div>
          {f.zelle_qr?.trim() && <QrCode value={f.zelle_qr.trim()} size={112} label="Zelle QR code preview" />}
        </div>
        <h3 style={{ margin: '8px 0 0' }}>Emails and reminders</h3>
        <div className="formgrid">
          <div><label className="l" htmlFor="s-dt">Daily digest time</label><input id="s-dt" type="time" className="input" value={f.digest_time} onChange={(e) => setF({ ...f, digest_time: e.target.value })} /></div>
          <div style={{ alignSelf: 'end' }}><label className="row" style={{ gap: 8, minHeight: 44 }}><input type="checkbox" checked={f.digest_enabled} onChange={(e) => setF({ ...f, digest_enabled: e.target.checked })} style={{ width: 18, height: 18 }} />Send the daily digest</label></div>
          <div style={{ gridColumn: 'span 2' }}><label className="l" htmlFor="s-rd">Payment reminders — days after due date</label><input id="s-rd" className="input" aria-describedby="s-rd-h" value={f.days} onChange={(e) => setF({ ...f, days: e.target.value })} /><p id="s-rd-h" className="muted" style={{ fontSize: 13, margin: '4px 0 0' }}>For example 0, 7, 14, 21 — 0 means on the due date.</p></div>
          <div><label className="l" htmlFor="s-lr">Late charge (% per month)</label><input id="s-lr" className="input num" inputMode="decimal" value={String(f.late_rate_monthly)} onChange={(e) => setF({ ...f, late_rate_monthly: e.target.value as unknown as number })} /></div>
          <div><label className="l" htmlFor="s-cm">Consultant multiplier (additional services)</label><input id="s-cm" className="input num" inputMode="decimal" value={String(f.consultant_multiplier)} onChange={(e) => setF({ ...f, consultant_multiplier: e.target.value as unknown as number })} /><span className="muted" style={{ fontSize: 12 }}>Consultant’s bill × this = what the owner pays. Used in agreements (8.1) and when adding a consultant’s additional service.</span></div>
        </div>
      </fieldset>
      {err && <p className="err" role="alert">{err}</p>}
      {msg && <p className="ok" role="status">{msg}</p>}
      {admin ? <div><button className="btn">Save firm settings</button></div> : <p className="muted">Only admins can change these.</p>}
    </form>
  )
}

function People({ me }: { me: string }) {
  const rates = useRates()
  const [customFor, setCustomFor] = useState<string | null>(null)
  const { data, error, reload } = useLoad(async () => {
    const people = must(await supabase.from('profiles').select('id, email, full_name, initials, title, role, util_target, bill_rate, rate_id, color').in('role', ['admin', 'staff']).order('full_name')) as Person[]
    const invites = must(await supabase.from('invites').select('email, role, full_name, created_at').in('role', ['admin', 'staff']).order('created_at', { ascending: false })) as Invite[]
    return { people, invites: invites.filter((i) => !people.some((p) => p.email.toLowerCase() === i.email.toLowerCase())) }
  })
  const [err, setErr] = useState(''); const [msg, setMsg] = useState('')
  const [inv, setInv] = useState({ email: '', full_name: '', role: 'staff' })
  const update = async (p: Person, patch: Partial<Person>) => {
    setErr(''); setMsg('')
    if (patch.role && p.id === me && patch.role !== 'admin') return setErr('You cannot remove your own admin access.')
    const r = await supabase.from('profiles').update(patch).eq('id', p.id)
    if (r.error) setErr(r.error.message); else { setMsg(`Updated ${p.full_name || p.email}.`); reload() }
  }
  const sendInvite = async (e: React.FormEvent) => {
    e.preventDefault(); setErr(''); setMsg('')
    const email = inv.email.trim().toLowerCase(); if (!email) return setErr('Enter an email.')
    const r = await supabase.from('invites').upsert({ email, full_name: inv.full_name.trim() || null, role: inv.role as 'staff' | 'admin', client_id: null, invited_by: me })
    if (r.error) return setErr(r.error.message)
    setMsg(`${email} can now sign in with that email address.`); setInv({ email: '', full_name: '', role: 'staff' }); reload()
  }
  const revoke = async (i: Invite) => { const r = await supabase.from('invites').delete().eq('email', i.email); if (r.error) setErr(r.error.message); else reload() }
  const num = (v: string) => (v.trim() === '' ? null : Number(v))

  return (
    <section className="card pad stack" aria-labelledby="people-h">
      <h2 id="people-h">People</h2>
      {error && <p className="err" role="alert">{error}</p>}
      <div className="tablewrap">
        <table className="table" style={{ minWidth: 760 }}>
          <thead><tr><th>Name</th><th>Role</th><th>Calendar color</th><th className="r">Utilization target (%)</th><th>Billable rate</th></tr></thead>
          <tbody>{data?.people.map((p) => (
            <tr key={p.id}>
              <td><strong>{p.full_name || p.email}</strong><div className="muted" style={{ fontSize: 13 }}>{p.title ? `${p.title} · ` : ''}{p.email}</div></td>
              <td><label className="sr" htmlFor={`r-${p.id}`}>Role for {p.email}</label>
                <select id={`r-${p.id}`} className="input inline-select" value={p.role} onChange={(e) => update(p, { role: e.target.value as Person['role'] })}>
                  <option value="staff">Staff</option><option value="admin">Admin</option><option value="none">No access</option></select></td>
              <td><div className="row" style={{ gap: 6, flexWrap: 'nowrap' }}><label className="sr" htmlFor={`c-${p.id}`}>Calendar color for {p.email}</label>
                <input id={`c-${p.id}`} type="color" value={p.color ?? '#9aa4b2'} onChange={(e) => update(p, { color: e.target.value })} style={{ width: 40, height: 32, padding: 2, border: '1px solid var(--line)', borderRadius: 6, background: '#fff' }} />
                {p.color && <button type="button" className="linkish" style={{ fontSize: 12 }} onClick={() => update(p, { color: null })}>Clear</button>}</div></td>
              <td className="r"><label className="sr" htmlFor={`u-${p.id}`}>Utilization target for {p.email}</label>
                <input id={`u-${p.id}`} className="input num" style={{ width: 90, textAlign: 'right' }} inputMode="decimal" defaultValue={p.util_target ?? ''} onBlur={(e) => { const v = num(e.target.value); if (v !== p.util_target) update(p, { util_target: v }) }} /></td>
              <td><label className="sr" htmlFor={`b-${p.id}`}>Billable rate for {p.email}</label>
                {/* a level from the rate table sets their role and rate together; Custom keeps a one-off rate */}
                <div className="row" style={{ gap: 6, flexWrap: 'nowrap' }}>
                  <select id={`b-${p.id}`} className="input inline-select" style={{ minWidth: 240 }} value={customFor === p.id || (!p.rate_id && p.bill_rate != null) ? '__custom' : p.rate_id ?? ''}
                    onChange={(e) => { const v = e.target.value
                      if (v === '__custom') { setCustomFor(p.id); return }
                      setCustomFor(null); update(p, v ? { rate_id: v } : { rate_id: null, bill_rate: null }) }}>
                    <option value="">No rate set</option>
                    {[...new Set((rates.data ?? []).map((r) => r.role))].map((role) => <optgroup key={role} label={role}>
                      {(rates.data ?? []).filter((r) => r.role === role).map((r) => <option key={r.id} value={r.id}>{r.level} — {money(r.rate)}/hr</option>)}</optgroup>)}
                    <option value="__custom">Custom rate…</option>
                  </select>
                  {(customFor === p.id || (!p.rate_id && p.bill_rate != null)) && <span className="row" style={{ gap: 4, flexWrap: 'nowrap' }}>$<input className="input num" aria-label={`Custom rate for ${p.email}`} style={{ width: 90, textAlign: 'right' }} inputMode="decimal" defaultValue={p.bill_rate ?? ''}
                    onBlur={(e) => { const v = num(e.target.value); if (v !== p.bill_rate || p.rate_id) update(p, { rate_id: null, bill_rate: v }) }} />/hr</span>}
                </div></td>
            </tr>))}</tbody>
        </table>
      </div>
      {err && <p className="err" role="alert">{err}</p>}
      {msg && <p className="ok" role="status">{msg}</p>}
      <h3 style={{ margin: '8px 0 0' }}>Invite a team member</h3>
      <form onSubmit={sendInvite} className="row" style={{ alignItems: 'flex-end' }}>
        <div><label className="l" htmlFor="i-n">Name</label><input id="i-n" className="input" value={inv.full_name} onChange={(e) => setInv({ ...inv, full_name: e.target.value })} /></div>
        <div><label className="l" htmlFor="i-e">Email</label><input id="i-e" type="email" required className="input" value={inv.email} onChange={(e) => setInv({ ...inv, email: e.target.value })} /></div>
        <div><label className="l" htmlFor="i-r">Role</label><select id="i-r" className="input" value={inv.role} onChange={(e) => setInv({ ...inv, role: e.target.value })}><option value="staff">Staff</option><option value="admin">Admin</option></select></div>
        <button className="btn">Invite</button>
      </form>
      <p className="muted" style={{ fontSize: 13, margin: 0 }}>Sign-in is invite-only. Once invited, they sign in with that email address. Clients are invited from the Clients page.</p>
      {data && data.invites.length > 0 && <>
        <h3 style={{ margin: '8px 0 0' }}>Waiting to sign in</h3>
        <table className="table"><tbody>{data.invites.map((i) => (
          <tr key={i.email}><td>{i.full_name || '—'}</td><td>{i.email}</td><td>{i.role === 'admin' ? 'Admin' : 'Staff'}</td>
            <td className="r"><button className="btn small secondary" onClick={() => revoke(i)}>Cancel invite</button></td></tr>))}</tbody></table>
      </>}
    </section>
  )
}

/** Extra choices for an agreement cover's Type (Settings → Agreement types). Each is saved on a project as one of the fixed categories. */
function AgreementTypes() {
  const [list, setList] = useState<AgreementType[] | null>(null)
  const [missing, setMissing] = useState(false)
  const [name, setName] = useState(''); const [filed, setFiled] = useState('FO')
  const [msg, setMsg] = useState(''); const [err, setErr] = useState('')
  useEffect(() => {
    void supabase.from('firm_settings').select('agreement_types').eq('id', 1).maybeSingle().then(({ data, error }) => {
      if (error) { setMissing(true); setList([]); return }
      setList(((data as { agreement_types?: AgreementType[] } | null)?.agreement_types) ?? [])
    })
  }, [])
  if (!list) return <p className="muted">Loading…</p>
  const save = async (next: AgreementType[], ok: string) => {
    setMsg(''); setErr('')
    const r = await supabase.from('firm_settings').update({ agreement_types: next }).eq('id', 1)
    if (r.error) return setErr(r.error.message)
    setList(next); setAgreementTypesCache(next); setMsg(ok)
  }
  const add = (e: React.FormEvent) => {
    e.preventDefault()
    const n = name.trim(); if (!n) return setErr('Name the type.')
    if ([...TYPE_OPTIONS.map(([, x]) => x), ...list.map((t) => t.name)].some((x) => x.toLowerCase() === n.toLowerCase())) return setErr('That type already exists.')
    let code = n.split(/\s+/).map((w) => w[0]).join('').replace(/[^A-Za-z]/g, '').toUpperCase().slice(0, 5) || 'T'
    const taken = new Set([...TYPE_OPTIONS.map(([c]) => c), ...list.map((t) => t.code)])
    if (taken.has(code)) { let i = 2; while (taken.has(code + i)) i++; code += i }
    void save([...list, { code, name: n, filed }], `Added ${n}.`).then(() => setName(''))
  }
  const catName = (c: string) => TYPE_OPTIONS.find(([k]) => k === c)?.[1] ?? c
  return (
    <div className="card pad stack">
      <h2>Agreement types</h2>
      <p className="muted" style={{ margin: 0 }}>Extra choices for the Type line on an agreement’s cover. Shell, Interior Finish-Out and Consultation are built in. On the project, each added type is filed under the category you pick.</p>
      {missing ? <p className="err" role="alert">Agreement types aren’t set up in the database yet (migration 0070).</p> : <>
        {list.length === 0 ? <p className="muted" style={{ margin: 0 }}>No added types.</p> :
          <table className="tbl"><thead><tr><th>Type</th><th>Code</th><th>Filed on the project as</th><th /></tr></thead>
            <tbody>{list.map((t, i) => <tr key={t.code}>
              <td><input className="input" aria-label={`Name of ${t.name}`} value={t.name} onChange={(e) => setList(list.map((x, j) => j === i ? { ...x, name: e.target.value } : x))} onBlur={() => void save(list, 'Saved.')} /></td>
              <td className="muted">{t.code}</td>
              <td><select className="input" aria-label={`${t.name} filed as`} value={t.filed} onChange={(e) => void save(list.map((x, j) => j === i ? { ...x, filed: e.target.value } : x), 'Saved.')}>{TYPE_OPTIONS.map(([c, n]) => <option key={c} value={c}>{n}</option>)}</select></td>
              <td><RowMenu label={`Actions for ${t.name}`} items={[{ label: 'Remove', danger: true, onSelect: () => void save(list.filter((_, j) => j !== i), `Removed ${t.name}. Agreements that already use it keep their wording.`) }]} /></td>
            </tr>)}</tbody></table>}
        <form onSubmit={add} className="row" style={{ alignItems: 'flex-end', gap: 8 }}>
          <div style={{ flex: 1, minWidth: 180 }}><label className="l" htmlFor="at-n">New type</label><input id="at-n" className="input" placeholder="e.g. Tenant Improvement" value={name} onChange={(e) => setName(e.target.value)} /></div>
          <div><label className="l" htmlFor="at-f">Filed as</label><select id="at-f" className="input" value={filed} onChange={(e) => setFiled(e.target.value)}>{TYPE_OPTIONS.map(([c, n]) => <option key={c} value={c}>{n}</option>)}</select></div>
          <button className="btn">Add</button>
        </form>
        <p className="muted" style={{ margin: 0, fontSize: 12 }}>Project categories stay {TYPE_OPTIONS.map(([c]) => catName(c)).join(', ')}; filters and project-number colours use those.</p>
      </>}
      {msg && <p className="muted" role="status" style={{ margin: 0 }}>{msg}</p>}{err && <p className="err" role="alert" style={{ margin: 0 }}>{err}</p>}
    </div>)
}
