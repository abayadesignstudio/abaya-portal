import { useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase, CATEGORY_NAME, SECTOR_COLOR, phaseLabel } from '../lib/supabase'
import { useAuth } from '../lib/auth'
import { useLoad, must } from '../lib/useQuery'
import { iso, mondayOf } from '../lib/time'
import './time-totals.css'
import { PageHeader } from '../components/Page'

/** Timesheet totals: hours per project (or per project type / sector) over any period, for you or (admins) anyone or the whole team. */
type Entry = { project_id: string; phase_id: string | null; minutes: number; work_date: string; profile_id: string; billable: boolean | null }
type Proj = { id: string; number: string; name: string; category: string | null; sector: string | null; status: string }
type Phase = { id: string; code: string; name?: string | null }
type Period = 'week' | 'month' | 'lastmonth' | 'year' | 'lastyear' | 'all' | 'custom'
type Group = 'project' | 'type' | 'sector'

const PERIODS: [Period, string][] = [['week', 'This week'], ['month', 'This month'], ['lastmonth', 'Last month'], ['year', 'This year'], ['lastyear', 'Last year'], ['all', 'All time'], ['custom', 'Dates…']]
const SECTOR_NAME: Record<string, string> = { commercial: 'Commercial', residential: 'Residential', medical: 'Medical', consultation: 'Consultation', civic: 'Civic', internal: 'Internal / overhead' }
const h1 = (min: number) => (Math.round(min / 6) / 10).toLocaleString('en-US', { minimumFractionDigits: 1, maximumFractionDigits: 1 })

function range(p: Period, from: string, to: string): [string | null, string | null] {
  const now = new Date(), y = now.getFullYear(), m = now.getMonth()
  switch (p) {
    case 'week': { const s = mondayOf(now); const e = new Date(s); e.setDate(e.getDate() + 6); return [iso(s), iso(e)] }
    case 'month': return [iso(new Date(y, m, 1)), iso(new Date(y, m + 1, 0))]
    case 'lastmonth': return [iso(new Date(y, m - 1, 1)), iso(new Date(y, m, 0))]
    case 'year': return [`${y}-01-01`, `${y}-12-31`]
    case 'lastyear': return [`${y - 1}-01-01`, `${y - 1}-12-31`]
    case 'custom': return [from || null, to || null]
    default: return [null, null]
  }
}

export default function TimeTotals() {
  const { profile } = useAuth()
  const admin = profile?.role === 'admin'
  const [who, setWho] = useState<string>(profile!.id) // a profile id, or 'all'
  const [period, setPeriod] = useState<Period>('year')
  const [from, setFrom] = useState(() => iso(new Date(new Date().getFullYear(), 0, 1)))
  const [to, setTo] = useState(() => iso(new Date()))
  const [group, setGroup] = useState<Group>('project')
  const [q, setQ] = useState('')
  const [open, setOpen] = useState<string | null>(null)
  const [start, end] = range(period, from, to)

  const people = useLoad(async () => admin ? must(await supabase.from('profiles').select('id, full_name, email').in('role', ['admin', 'staff']).order('full_name')) as { id: string; full_name: string | null; email: string }[] : [], [admin])
  const meta = useLoad(async () => {
    const projects = must(await supabase.from('projects').select('id, number, name, category, sector, status')) as Proj[]
    const phases = must(await supabase.from('phases').select('id, code, name')) as Phase[]
    return { projects: Object.fromEntries(projects.map((p) => [p.id, p])), phases: Object.fromEntries(phases.map((p) => [p.id, p])) }
  }, [])
  const data = useLoad(async () => {
    const out: Entry[] = []
    for (let off = 0; ; off += 1000) { // the API returns at most 1,000 rows a call
      let r = supabase.from('time_entries').select('project_id, phase_id, minutes, work_date, profile_id, billable').order('work_date').range(off, off + 999)
      if (who !== 'all') r = r.eq('profile_id', who)
      if (start) r = r.gte('work_date', start)
      if (end) r = r.lte('work_date', end)
      const rows = must(await r) as Entry[]
      out.push(...rows)
      if (rows.length < 1000) break
    }
    return out
  }, [who, start, end])

  const rows = useMemo(() => {
    const P = meta.data?.projects ?? {}, PH = meta.data?.phases ?? {}
    const by = new Map<string, { key: string; label: string; sub: string; color?: string; min: number; n: number; billable: number; last: string; parts: Map<string, number> }>()
    for (const e of data.data ?? []) {
      const p = P[e.project_id]
      const key = group === 'project' ? e.project_id : group === 'type' ? (p?.category ?? '—') : (p?.sector ?? '—')
      const label = group === 'project' ? (p ? `${p.number}` : 'Unknown project') : group === 'type' ? (CATEGORY_NAME[key] ?? 'No type') : (SECTOR_NAME[key] ?? 'No sector')
      const sub = group === 'project' ? (p?.name ?? '') : ''
      const g = by.get(key) ?? { key, label, sub, color: group === 'project' ? SECTOR_COLOR[p?.sector ?? ''] : group === 'sector' ? SECTOR_COLOR[key] : undefined, min: 0, n: 0, billable: 0, last: '', parts: new Map() }
      g.min += e.minutes; g.n += 1; if (e.billable !== false) g.billable += e.minutes; if (e.work_date > g.last) g.last = e.work_date
      // breakdown: phases for a project; projects for a type or sector
      const part = group === 'project' ? (e.phase_id && PH[e.phase_id] ? phaseLabel(PH[e.phase_id]) : 'No phase') : (p ? `${p.number} · ${p.name}` : 'Unknown project')
      g.parts.set(part, (g.parts.get(part) ?? 0) + e.minutes)
      by.set(key, g)
    }
    const s = q.trim().toLowerCase()
    return [...by.values()].filter((g) => !s || `${g.label} ${g.sub}`.toLowerCase().includes(s)).sort((a, b) => b.min - a.min)
  }, [data.data, meta.data, group, q])
  const total = rows.reduce((t, g) => t + g.min, 0)

  const csv = () => {
    const lines = [[group === 'project' ? 'Project' : group === 'type' ? 'Type' : 'Sector', 'Name', 'Hours', 'Entries', 'Last entry'].join(',')]
    for (const g of rows) lines.push([g.label, g.sub, h1(g.min), g.n, g.last].map((v) => `"${String(v).replace(/"/g, '""')}"`).join(','))
    lines.push(['Total', '', h1(total), rows.reduce((t, g) => t + g.n, 0), ''].join(','))
    const a = document.createElement('a')
    a.href = URL.createObjectURL(new Blob([lines.join('\n')], { type: 'text/csv' }))
    a.download = `time-totals-${start ?? 'all'}-to-${end ?? 'now'}.csv`; a.click(); URL.revokeObjectURL(a.href)
  }
  const whoName = who === 'all' ? 'Everyone' : who === profile!.id ? 'Me' : (people.data ?? []).find((p) => p.id === who)?.full_name ?? ''

  return (
    <div className="stack tt-page">
      <PageHeader title="Time totals" actions={<Link to="/time" className="tt-back">Weekly timesheet ›</Link>} />

      <div className="tt-filters">
        {admin && (people.data ?? []).length > 1 && <label className="tt-f"><span className="l">Whose hours</span>
          <select className="input" value={who} onChange={(e) => setWho(e.target.value)}>
            <option value={profile!.id}>Me</option>
            <option value="all">Everyone</option>
            {(people.data ?? []).filter((p) => p.id !== profile!.id).map((p) => <option key={p.id} value={p.id}>{p.full_name ?? p.email}</option>)}
          </select></label>}
        <label className="tt-f"><span className="l">Period</span>
          <select className="input" value={period} onChange={(e) => setPeriod(e.target.value as Period)}>
            {PERIODS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
        {period === 'custom' && <>
          <label className="tt-f"><span className="l">From</span><input className="input" type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
          <label className="tt-f"><span className="l">To</span><input className="input" type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label></>}
        <label className="tt-f tt-search"><span className="l">Find</span>
          <input className="input" type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Project number or name" /></label>
      </div>
      <div className="cvp-seg tt-seg" role="group" aria-label="Group by">
        {([['project', 'By project'], ['type', 'By type'], ['sector', 'By sector']] as [Group, string][]).map(([k, l]) =>
          <button key={k} type="button" aria-pressed={group === k} onClick={() => { setGroup(k); setOpen(null) }}>{l}</button>)}
      </div>

      <div className="tt-sum card" aria-live="polite">
        <span className="tt-cap">{whoName} · {PERIODS.find(([k]) => k === period)?.[1]}{start || end ? ` · ${start ? fmt(start) : '…'} – ${end ? fmt(end) : 'today'}` : ''}</span>
        <span className="tt-big num">{data.loading && !data.data ? '…' : h1(total)} <small>h</small></span>
        <span className="muted">{rows.length} {group === 'project' ? 'project' : group === 'type' ? 'type' : 'sector'}{rows.length === 1 ? '' : 's'}{q ? ` matching “${q}”` : ''}</span>
      </div>

      {(data.error || meta.error) && <p className="err" role="alert">{data.error ?? meta.error}</p>}
      {!data.loading && rows.length === 0 && <p className="muted tt-empty">No time logged in this period.</p>}
      {rows.length > 0 && <ul className="tt-list card" aria-label="Hours">
        {rows.map((g) => {
          const isOpen = open === g.key
          return <li key={g.key}>
            <button type="button" className="tt-item" aria-expanded={isOpen} onClick={() => setOpen(isOpen ? null : g.key)}>
              {g.color && <i className="tt-dot" style={{ background: g.color }} />}
              <span className="tt-label"><strong>{g.label}</strong>{g.sub && <small>{g.sub}</small>}</span>
              <span className="tt-h"><b className="num">{h1(g.min)}</b><small>{total ? Math.round(g.min / total * 100) : 0}%</small></span>
              <span className="tt-chev" aria-hidden="true">{isOpen ? '⌃' : '⌄'}</span>
            </button>
            <span className="tt-bar" aria-hidden="true"><span style={{ width: `${total ? g.min / rows[0].min * 100 : 0}%` }} /></span>
            {isOpen && <div className="tt-more">
              <ul>{[...g.parts.entries()].sort((a, b) => b[1] - a[1]).map(([k, m]) => <li key={k}><span>{k}</span><b className="num">{h1(m)}</b></li>)}</ul>
              <p className="muted">{g.n} entr{g.n === 1 ? 'y' : 'ies'} · last {fmt(g.last)}{g.billable !== g.min ? ` · ${h1(g.min - g.billable)} h not billable` : ''}
                {group === 'project' && <> · <Link to={`/projects/${g.key}`}>Open project</Link></>}</p>
            </div>}
          </li>
        })}
      </ul>}
      {rows.length > 0 && <button type="button" className="btn secondary tt-csv" onClick={csv}>Download CSV</button>}
    </div>
  )
}
const fmt = (d: string) => new Date(d + 'T12:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })
