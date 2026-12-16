import { useEffect, useRef, useState } from 'react'
import { phaseLabel } from '../lib/supabase'
import { ACTIVITIES, OVERHEAD, iso, announceTimeChange } from '../lib/time'
import { useRoles, useRates, rateForRole } from '../lib/roles'
import { useAuth } from '../lib/auth'
import { supabase } from '../lib/supabase'
import { useTimer, uniqueRecent, clockOf, EMPTY_FIELDS, lineDurations, fmtSpan, type TimerApi, type TimerFields, type TodayTask } from './useTimer'
import Combobox, { sectorColor } from './Combobox'
import GearIcon from './GearIcon'
import RolePicker from './RolePicker'
import { useTimerPip, TimerPipView, pipSupported } from './TimerPip'

/** The time-entry form and recent list, shared by the sidebar popover and the phone sheet. */
export function TimerPanel({ api, idPrefix, onDone, onCancel, extra }: { api: TimerApi; idPrefix: string; onDone: () => void; onCancel: () => void; extra?: React.ReactNode }) {
  const [view, setView] = useState<'form' | 'recent'>('form')
  const { v, setField, setV, err, busy, running, clock, projects, proj, isOverhead } = api
  const set = (k: keyof TimerFields) => (e: React.ChangeEvent<HTMLSelectElement | HTMLTextAreaElement>) => setField(k, e.target.value)
  const suggested = api.defaultRole(v.project_id)
  useEffect(() => { if (!running && !v.role_label && !v.bill_rate && suggested) setV((o) => (o.role_label ? o : { ...o, role_label: suggested })) }, [suggested, running, v.role_label, v.bill_rate, setV])
  const recents = uniqueRecent(api.recent)
  const id = (s: string) => idPrefix + s
  return (
    <>
      <div className="row between" style={{ padding: '12px 18px', borderBottom: '1px solid var(--line)' }}>
        <button type="button" className="linkbtn" onClick={() => { if (view === 'form') api.refreshRecent(); setView(view === 'form' ? 'recent' : 'form') }}>{view === 'form' ? '‹ Recent entries' : '‹ Back'}</button>
        <button type="button" className="linkbtn" onClick={api.reset}>Reset</button>
      </div>
      {view === 'recent' ? (
        <ul style={{ listStyle: 'none', margin: 0, padding: 8, maxHeight: 420, overflowY: 'auto' }}>
          {recents.length === 0 && <li className="muted" style={{ padding: 12 }}>No entries yet.</li>}
          {recents.map((r, i) => <li key={i}><button type="button" className="recent" onClick={() => { setV({ project_id: r.project_id, phase_id: r.phase_id ?? '', role_label: r.role_label ?? '', activity: r.activity ?? '', note: '', bill_rate: '' }); setView('form') }}>
            <strong>{r.projects?.number === 'OH' ? 'Overhead' : `${r.projects?.number} · ${r.projects?.name}`}</strong><span className="muted">{[r.phases?.code, r.role_label, r.activity].filter(Boolean).join(' · ') || '—'}</span></button></li>)}
        </ul>
      ) : (
        <div className="stack" style={{ padding: 18, gap: 10 }}>
          <h2 style={{ fontSize: 22 }}>{running ? <>{api.paused ? 'Paused' : 'Running'} <span className="num" style={{ color: api.paused ? '#b54708' : '#039855' }}>{clock}</span></> : 'Time entry'}</h2>
          <Combobox id={id('p')} label="Project" placeholder="Search projects" value={v.project_id} onChange={(x) => setField('project_id', x)}
            options={projects.map((p) => p.number === 'OH' ? { value: p.id, label: 'Overhead', search: 'OH overhead' } : { value: p.id, chip: p.number, color: sectorColor(p.sector), label: p.name })} />
          {!isOverhead && <Combobox id={id('ph')} label="Phase" placeholder={proj && proj.phases.length === 0 ? 'No phases set up yet' : 'Phase'} disabled={!proj || proj.phases.length === 0}
            value={v.phase_id} onChange={(x) => setField('phase_id', x)}
            options={(proj?.phases ?? []).map((x) => ({ value: x.id, chip: x.code, color: 'var(--navy, #02253d)', label: phaseLabel(x) }))} />}
          <div className="tm-pair">
            <RolePicker id={id('r')} role={v.role_label} rate={v.bill_rate} onChange={(role, rate) => setV((o) => ({ ...o, role_label: role, bill_rate: rate }))} />
            <div><label className="sr" htmlFor={id('a')}>Activity</label><select id={id('a')} className="input" value={v.activity} onChange={set('activity')}><option value="">{isOverhead ? 'Overhead type' : 'Activity'}</option>{(isOverhead ? OVERHEAD : ACTIVITIES).map((a) => <option key={a}>{a}</option>)}</select></div>
          </div>
          {running && <TimerLog api={api} id={id('log')} autoFocus />}
          <label className="sr" htmlFor={id('n')}>Note</label>
          <textarea id={id('n')} className="input" rows={2} placeholder="Add a note (optional)" value={v.note} onChange={set('note')} style={{ background: '#f6f5f2', border: 0 }} />
          {extra}
          {err && <p className="err" role="alert">{err}</p>}
          {!running ? (
            <div className="row between"><button type="button" className="btn secondary" onClick={onCancel}>Cancel</button>
              <button type="button" className="btn" disabled={!v.project_id || busy} onClick={async () => { if (await api.start()) onDone() }}>Start timer</button></div>
          ) : (
            <div className="stack" style={{ gap: 8 }}>
              <div className="tm-pair">
                {api.paused
                  ? <button type="button" className="btn secondary" disabled={busy} onClick={api.resume}>▶ Resume</button>
                  : <button type="button" className="btn secondary" disabled={busy} onClick={api.pause}>❚❚ Pause</button>}
                <button type="button" className="btn" disabled={busy} onClick={async () => { if (await api.stop()) onDone() }}>■ End &amp; log</button></div>
              <button type="button" className="btn secondary" disabled={busy} onClick={api.switchTask} title="Logs the running time, then starts the task above">Switch task</button>
              <div className="row between"><button type="button" className="linkbtn" disabled={busy} onClick={async () => { if (await api.save()) onDone() }}>Save changes</button>
                <span className="row" style={{ gap: 14 }}>
                  <button type="button" className="linkbtn" disabled={busy} onClick={() => { if (window.confirm('Restart this timer from 00:00? The time so far won’t be logged.')) api.restart() }}>Restart</button>
                  <button type="button" className="linkbtn" style={{ color: 'var(--red)' }} disabled={busy} onClick={api.discard}>Discard time</button></span></div>
            </div>
          )}
        </div>
      )}
    </>
  )
}


/** "1.5", "1:30", "90m", "2h" → minutes (0 if unreadable). */
/** "What I'm doing right now": one line per task, each shown with how long it has lasted (until the next line). */
export function TimerLog({ api, id, autoFocus, compact }: { api: TimerApi; id: string; autoFocus?: boolean; compact?: boolean }) {
  const [text, setText] = useState('')
  // how long each line has lasted so far: to the next line, the newest still running
  const lines = lineDurations(api.v.note, api.elapsed / 1000, Date.now())
  const shown = lines
  // keep the newest line in view
  const listRef = useRef<HTMLUListElement>(null)
  useEffect(() => { const el = listRef.current; if (el) el.scrollTop = el.scrollHeight }, [lines.length])
  const send = async (e: React.FormEvent) => { e.preventDefault(); if (!text.trim() || api.busy) return; if (await api.log(text)) setText('') }
  return (
    <div className={'tlog' + (compact ? ' compact' : '')}>
      {shown.length > 0 && <ul ref={listRef} className="tlog-list" aria-label="Notes on this timer" tabIndex={0}>{shown.map((l, i) => <li key={i}><span className="tlog-text">{l.text}</span><span className="num tlog-dur" title={`Noted at ${l.at}`}>{fmtSpan(l.sec)}</span></li>)}</ul>}
      <form className="tlog-form" onSubmit={send}>
        <label className="sr" htmlFor={id}>What are you doing right now?</label>
        <input id={id} className="input" value={text} onChange={(e) => setText(e.target.value)} placeholder="What are you doing right now?" maxLength={200} autoComplete="off" autoFocus={autoFocus} />
        <button type="submit" className="tlog-send" disabled={!text.trim() || api.busy} aria-label="Add this note with the current time" title="Add (Enter)">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M12 19V5M5 12l7-7 7 7" /></svg></button>
      </form>
    </div>)
}

export function parseDuration(s: string): number {
  const t = s.trim().toLowerCase()
  if (!t) return 0
  let m = /^(\d+):(\d{1,2})$/.exec(t); if (m) return +m[1] * 60 + +m[2]
  m = /^(\d+(?:\.\d+)?)\s*m(in)?s?$/.exec(t); if (m) return Math.round(+m[1])
  m = /^(\d+(?:\.\d+)?)\s*(h|hr|hrs|hours?)?$/.exec(t); if (m) return Math.round(+m[1] * 60)
  return 0
}
const fmtHours = (min: number) => (min / 60).toFixed(2).replace(/\.?0+$/, '')

/** Manual time entry: project, phase, role, activity, date, duration, note. Saves a finished entry. */
export function ManualPanel({ api, me, idPrefix, onDone, onCancel }: { api: TimerApi; me: string; idPrefix: string; onDone: () => void; onCancel: () => void }) {
  const [f, setF] = useState<TimerFields>(EMPTY_FIELDS)
  const [date, setDate] = useState(iso(new Date()))
  const [dur, setDur] = useState('')
  const [err, setErr] = useState(''); const [busy, setBusy] = useState(false)
  const id = (x: string) => idPrefix + x
  const proj = api.projects.find((p) => p.id === f.project_id)
  const isOverhead = proj?.number === 'OH'
  const set = (k: keyof TimerFields, v: string) => setF((o) => ({ ...o, [k]: v, ...(k === 'project_id' ? { phase_id: '', activity: '', role_label: api.defaultRole(v), bill_rate: '' } : {}) }))
  // your standard role shows as soon as the panel opens (and your project role once you pick a project)
  const suggested = api.defaultRole(f.project_id)
  useEffect(() => { if (!f.role_label && !f.bill_rate && suggested) setF((o) => (o.role_label ? o : { ...o, role_label: suggested })) }, [suggested, f.role_label, f.bill_rate])
  const minutes = parseDuration(dur)
  const bump = (m: number) => setDur(fmtHours(Math.max(0, minutes + m)))
  const save = async () => {
    if (!f.project_id) return setErr('Choose a project.')
    if (!(minutes > 0)) return setErr('Enter how long you worked, e.g. 1.5 or 1:30.')
    if (minutes > 24 * 60) return setErr('That’s more than 24 hours. Split it across days.')
    setBusy(true); setErr('')
    const row = { project_id: f.project_id, phase_id: f.phase_id || null, role_label: f.role_label || null, activity: f.activity || null, note: f.note || null,
      bill_rate: f.bill_rate !== '' && isFinite(Number(f.bill_rate)) ? Number(f.bill_rate) : null }
    const { error } = await supabase.from('time_entries').insert({ profile_id: me, ...row, work_date: date, minutes })
    if (!error) await supabase.from('timesheet_rows').insert({ profile_id: me, project_id: row.project_id, phase_id: row.phase_id, role_label: row.role_label, activity: row.activity, bill_rate: row.bill_rate })
    setBusy(false)
    if (error) return setErr(error.message)
    announceTimeChange(); api.refreshRecent(); onDone()
  }
  return (
    <div className="stack" style={{ padding: 18, gap: 10 }}>
      <h2 style={{ fontSize: 22, margin: 0 }}>Manual entry</h2>
      <Combobox id={id('p')} label="Project" placeholder="Search projects" value={f.project_id} onChange={(x) => set('project_id', x)}
        options={api.projects.map((p) => p.number === 'OH' ? { value: p.id, label: 'Overhead', search: 'OH overhead' } : { value: p.id, chip: p.number, color: sectorColor(p.sector), label: p.name })} />
      {!isOverhead && <Combobox id={id('ph')} label="Phase" placeholder={proj && proj.phases.length === 0 ? 'No phases set up yet' : 'Phase'} disabled={!proj || proj.phases.length === 0}
        value={f.phase_id} onChange={(x) => set('phase_id', x)}
        options={(proj?.phases ?? []).map((x) => ({ value: x.id, chip: x.code, color: 'var(--navy, #02253d)', label: phaseLabel(x) }))} />}
      <div className="tm-pair">
      <RolePicker id={id('r')} role={f.role_label} rate={f.bill_rate} onChange={(role, rate) => setF((o) => ({ ...o, role_label: role, bill_rate: rate }))} />
      <div><label className="sr" htmlFor={id('a')}>Activity</label><select id={id('a')} className="input" value={f.activity} onChange={(e) => set('activity', e.target.value)}><option value="">{isOverhead ? 'Overhead type' : 'Activity'}</option>{(isOverhead ? OVERHEAD : ACTIVITIES).map((a) => <option key={a}>{a}</option>)}</select></div>
      </div>
      <div><label className="l" htmlFor={id('d')}>Date</label><input id={id('d')} type="date" className="input" value={date} max={iso(new Date())} onChange={(e) => setDate(e.target.value)} /></div>
      <div><label className="l" htmlFor={id('h')}>Hours</label><input id={id('h')} className="input num" inputMode="decimal" placeholder="e.g. 1.5 or 1:30" value={dur} onChange={(e) => setDur(e.target.value)} aria-describedby={id('hh')} />
        <div className="row" style={{ gap: 6, marginTop: 6 }} id={id('hh')}>
          {([[15, '+15 min'], [30, '+30 min'], [60, '+1 hr']] as const).map(([m, l]) => <button key={m} type="button" className="btn small secondary" style={{ flex: 1, padding: 0 }} onClick={() => bump(m)}>{l}</button>)}
        </div>
        {minutes > 0 && <p className="muted" style={{ margin: '4px 0 0', fontSize: 12 }}>{Math.floor(minutes / 60)} h {minutes % 60} min</p>}</div>
      <label className="sr" htmlFor={id('n')}>Note</label>
      <textarea id={id('n')} className="input" rows={2} placeholder="Add a note (optional)" value={f.note} onChange={(e) => set('note', e.target.value)} style={{ background: '#f6f5f2', border: 0 }} />
      {err && <p className="err" role="alert" style={{ margin: 0 }}>{err}</p>}
      <div className="row between"><button type="button" className="btn secondary" onClick={onCancel}>Cancel</button>
        <button type="button" className="btn" disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Log time'}</button></div>
    </div>
  )
}

export function PlayIcon({ running, pause }: { running: boolean; pause?: boolean }) {
  return (
    <span aria-hidden="true" style={{ width: 28, height: 28, flex: 'none', borderRadius: '50%', background: running ? '#039855' : '#9a8f63', display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}>
      {pause ? <svg width="10" height="11" viewBox="0 0 10 11"><rect width="3.4" height="11" rx="1" fill="#fff" /><rect x="6.6" width="3.4" height="11" rx="1" fill="#fff" /></svg>
        : running ? <svg width="10" height="10" viewBox="0 0 10 10"><rect width="10" height="10" rx="1" fill="#fff" /></svg>
        : <svg width="12" height="12" viewBox="0 0 12 12" style={{ marginLeft: 2 }}><path d="M1 0.8 L11 6 L1 11.2 Z" fill="#02253d" /></svg>}
    </span>)
}

/** Sidebar timer (desktop). The circle starts the timer (or stops and logs it while running); the clock opens the
 *  running entry; "+" opens a manual entry. Panels open over the page, beside the sidebar, level with the button.
 *  The phone bar (MobileTimer) shares the same timer state via useTimer. */
export default function SidebarTimer({ me }: { me: string }) {
  const api = useTimer(me)
  const [open, setOpen] = useState<null | 'timer' | 'manual' | 'task'>(null)
  const [flash, setFlash] = useState('')
  // a task picked from today's list: the bar shows ▶ / its time today / ⚙ until you start it or pick another
  const [selKey, setSelKey] = useState<string | null>(null)
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (!open) return
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(null) }
    // a click that removed its own element (e.g. choosing an option closes the dropdown list) isn't an outside click
    const onClick = (e: MouseEvent) => { const t = e.target as Node; if (box.current && t.isConnected && !box.current.contains(t)) setOpen(null) }
    window.addEventListener('keydown', onKey); const tm = setTimeout(() => window.addEventListener('mousedown', onClick))
    return () => { clearTimeout(tm); window.removeEventListener('keydown', onKey); window.removeEventListener('mousedown', onClick) }
  }, [open])
  useEffect(() => { if (!flash) return; const t = setTimeout(() => setFlash(''), 3500); return () => clearTimeout(t) }, [flash])
  const running = !!api.running
  // when a timer stops (here, on the phone or by Discard), let go of the task: the bar goes back to ▶ Timer +.
  // A task is only picked up again by clicking it in today's list.
  const wasRunning = useRef(running)
  useEffect(() => { if (wasRunning.current && !running) setSelKey(null); wasRunning.current = running }, [running])
  // the circle: start (opens the form) · pause while running · resume while paused
  const circle = async () => {
    if (running) { if (api.paused) await api.resume(); else await api.pause(); return }
    setOpen(open === 'timer' ? null : 'timer')
  }
  const end = async () => { if (await api.stop()) { setSelKey(null); setOpen(null); setFlash('Time logged.') } else setOpen('timer') }
  const r = api.running
  const sameAsRunning = (t: TodayTask) => !!r && r.project_id === t.project_id && (r.phase_id ?? null) === t.phase_id && (r.role_label ?? null) === t.role_label && (r.activity ?? null) === t.activity
  const sel = api.today.find((t) => t.key === selKey && !sameAsRunning(t)) ?? null
  const play = async () => { if (sel && (await api.pickUp(sel))) { setSelKey(null); setOpen(null) } }
  const pip = useTimerPip()
  return (
    <div ref={box} className="stimer">
      {pip.win && <TimerPipView api={api} win={pip.win} onBack={() => { window.focus(); pip.close() }} />}
      {pipSupported() && <button type="button" className="stimer-popout" onClick={() => (pip.win ? pip.close() : pip.open())} aria-pressed={!!pip.win}
        title={pip.win ? 'Close the floating timer' : 'Pop out: a small timer window that stays on top of other windows'}>
        <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden="true"><rect x="3" y="3" width="18" height="18" rx="3" /><rect x="11" y="11" width="8" height="8" rx="1.5" /></svg>
        {pip.win ? 'Floating timer on' : 'Pop out timer'}</button>}
      <TodayList api={api} selected={sel?.key ?? null} onSelect={(t) => { setSelKey(sel?.key === t.key || sameAsRunning(t) ? null : t.key); if (open === 'task') setOpen(null) }} />
      {open && (
        <div className="stimer-pop" role="dialog" aria-label={open === 'manual' ? 'Manual time entry' : 'Timer'}>
          {open === 'manual'
            ? <ManualPanel api={api} me={me} idPrefix="tmm-" onDone={() => { setOpen(null); setFlash('Time logged.') }} onCancel={() => setOpen(null)} />
            : open === 'task' && sel ? <TaskSettings api={api} me={me} task={sel} onPlay={play} onClose={() => setOpen(null)} onRekey={setSelKey} />
            : <TimerPanel api={api} idPrefix="tm-" onDone={() => setOpen(null)} onCancel={() => setOpen(null)} />}
        </div>)}
      <div className={'stimer-bar' + (sel ? ' selb' : running ? ' run' + (api.paused ? ' paused' : '') : '')}>
        {sel ? (
          // a recorded task is selected: ▶ carries on from its time today, ⚙ adds time or a note
          <div className="stimer-pill sel">
            <button type="button" className="stimer-pbtn" onClick={play} disabled={api.busy} aria-label={`Start the timer on ${taskName(sel)}${running ? ' (ends the current timer first)' : ''}`} title="Start">
              <svg width="12" height="13" viewBox="0 0 12 13" aria-hidden="true"><path d="M1.5 1L11 6.5 1.5 12z" fill="currentColor" /></svg></button>
            <span className="stimer-clock num" title={`${taskName(sel)} so far today`}>{clockOf(sel.minutes * 60000)}<small className="stimer-paused">{taskName(sel)}</small></span>
            <button type="button" className="stimer-pbtn" onClick={() => setOpen(open === 'task' ? null : 'task')} aria-expanded={open === 'task'} aria-label={`Add time or a note to ${taskName(sel)}`} title="Add time or a note">
              <GearIcon size={18} /></button>
            <button type="button" className="stimer-pbtn stimer-x" onClick={() => { setSelKey(null); if (open === 'task') setOpen(null) }} aria-label={`Release ${taskName(sel)}`} title="Release (start a new timer instead)">
              <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d="M1 1l8 8M9 1L1 9" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></svg></button>
          </div>
        ) : running ? (
          // running: one green pill (amber while paused): pause / resume on the left, the time in the middle, stop on the right
          <div className={'stimer-pill' + (api.paused ? ' paused' : '')}>
            <button type="button" className="stimer-pbtn" onClick={circle} disabled={api.busy} aria-label={api.paused ? 'Resume the timer' : 'Pause the timer'} title={api.paused ? 'Resume' : 'Pause'}>
              {api.paused ? <svg width="12" height="13" viewBox="0 0 12 13" aria-hidden="true"><path d="M1.5 1L11 6.5 1.5 12z" fill="currentColor" /></svg>
                : <svg width="12" height="13" viewBox="0 0 12 13" aria-hidden="true"><rect x="1" width="3.6" height="13" rx="1" fill="currentColor" /><rect x="7.4" width="3.6" height="13" rx="1" fill="currentColor" /></svg>}
            </button>
            <button type="button" className="stimer-clock num" onClick={() => setOpen(open === 'timer' ? null : 'timer')} aria-expanded={open === 'timer'} title="Edit or switch the running entry">
              {api.clock}{api.paused && <small className="stimer-paused">Paused</small>}</button>
            <button type="button" className="stimer-pbtn" onClick={end} disabled={api.busy} aria-label="End and log the time" title="End & log">
              <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden="true"><rect width="12" height="12" rx="2" fill="currentColor" /></svg></button>
          </div>
        ) : <>
          <button type="button" className="stimer-go" onClick={circle} aria-label="Start a timer" title="Start a timer"><PlayIcon running={false} /></button>
          <span className="stimer-label">{flash || 'Timer'}</span>
        </>}
        {!sel && !running && <button type="button" className="stimer-add" onClick={() => setOpen(open === 'manual' ? null : 'manual')} aria-expanded={open === 'manual'} aria-label="Add a manual time entry" title="Manual entry">
          <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M8 2v12M2 8h12" stroke="currentColor" strokeWidth="2" strokeLinecap="round" /></svg>
        </button>}
      </div>
    </div>
  )
}

const taskName = (t: TodayTask) => t.projects?.number === 'OH' ? `Overhead${t.activity ? ' · ' + t.activity : ''}` : `${t.projects?.number ?? ''} ${t.phases?.code ?? ''}`.trim()
const hm = (min: number) => `${Math.floor(min / 60)}:${String(min % 60).padStart(2, '0')}`

/** Above the timer: what I've logged today, one line per task. Click a line to select it (the bar below then offers ▶ and ⚙). */
function TodayList({ api, selected, onSelect }: { api: TimerApi; selected: string | null; onSelect: (t: TodayTask) => void }) {
  const r = api.running
  const isCurrent = (t: TodayTask) => !!r && r.project_id === t.project_id && (r.phase_id ?? null) === t.phase_id && (r.role_label ?? null) === t.role_label && (r.activity ?? null) === t.activity
  const list = api.today
  if (!list.length && !r) return null
  const proj = r ? api.projects.find((p) => p.id === r.project_id) : null
  // logged time only: the running clock is in the bar below, not repeated here
  const rows: (TodayTask & { current?: boolean })[] = list.map((t) => (isCurrent(t) ? { ...t, current: true } : t))
  if (r && !list.some(isCurrent) && proj) rows.unshift({ key: 'running', project_id: r.project_id, phase_id: r.phase_id, role_label: r.role_label, activity: r.activity, minutes: 0, last: '', current: true,
    projects: { number: proj.number, name: proj.name, sector: proj.sector ?? null }, phases: r.phase_id ? { code: proj.phases.find((x) => x.id === r.phase_id)?.code ?? '' } : null })
  const total = rows.reduce((a, t) => a + t.minutes, 0)
  return (
    <section className="stoday" aria-label="Logged today">
      <div className="stoday-h"><span>Today</span><span className="num">{hm(total)}</span></div>
      <ul>{rows.map((t) => {
        const oh = t.projects?.number === 'OH'
        return <li key={t.key}>
          <button type="button" className={'stoday-row' + (t.current ? (api.paused ? ' on paused' : ' on') : '') + (selected === t.key ? ' sel' : '')} aria-pressed={selected === t.key}
            onClick={() => onSelect(t)} title={t.current ? 'Timer is on this task' : 'Select to start it again, add time or a note'}>
            <span className="stoday-txt">
              <span className="stoday-chip" style={{ background: oh ? '#6b7280' : sectorColor(t.projects?.sector ?? null) }}>{oh ? 'OH' : t.projects?.number}</span>
              <span className="stoday-name">{oh ? (t.activity || 'Overhead') : t.projects?.name}{!oh && (t.phases?.code || t.activity) ? <span className="stoday-sub"> · {[t.phases?.code, t.activity].filter(Boolean).join(' · ')}</span> : null}</span>
            </span>
            <span className="num stoday-t">{t.current && <span className="stoday-dot" aria-label={api.paused ? 'timer paused' : 'timer running'} />}{t.current && t.key === 'running' ? <span className="stoday-now">{api.paused ? 'Paused' : 'Now'}</span> : hm(t.minutes)}</span>
          </button>
        </li>
      })}</ul>
    </section>)
}

/** ⚙ for a recorded task: add time in quick steps, add a note, or start it again. */
function TaskSettings({ api, me, task, onPlay, onClose, onRekey }: { api: TimerApi; me: string; task: TodayTask; onPlay: () => void; onClose: () => void; onRekey: (key: string) => void }) {
  // type of service: phase, role and activity (changing them relabels today's time on this task)
  const [svc, setSvc] = useState({ phase_id: task.phase_id ?? '', role_label: task.role_label ?? '', activity: task.activity ?? '' })
  const roles = useRoles(); const rates = useRates(); const { profile } = useAuth()
  useEffect(() => { setSvc({ phase_id: task.phase_id ?? '', role_label: task.role_label ?? '', activity: task.activity ?? '' }) }, [task.key])
  const oh = task.projects?.number === 'OH'
  const svcProj = api.projects.find((p) => p.id === task.project_id)
  const svcChanged = svc.phase_id !== (task.phase_id ?? '') || svc.role_label !== (task.role_label ?? '') || svc.activity !== (task.activity ?? '')
  const saveSvc = async () => {
    setBusy(true); setErr(''); setMsg('')
    const roleChanged = svc.role_label !== (task.role_label ?? '')
    const r = rateForRole(svc.role_label, (profile as { title?: string | null } | null)?.title, rates)
    let q = supabase.from('time_entries').update({ phase_id: svc.phase_id || null, role_label: svc.role_label || null, activity: svc.activity || null, ...(roleChanged ? { bill_rate: r ? Number(r) : null } : {}) })
      .eq('profile_id', me).eq('work_date', iso(new Date())).eq('project_id', task.project_id)
    q = task.phase_id ? q.eq('phase_id', task.phase_id) : q.is('phase_id', null)
    q = task.role_label ? q.eq('role_label', task.role_label) : q.is('role_label', null)
    q = task.activity ? q.eq('activity', task.activity) : q.is('activity', null)
    const { error } = await q
    if (!error) await supabase.from('timesheet_rows').insert({ profile_id: me, project_id: task.project_id, phase_id: svc.phase_id || null, role_label: svc.role_label || null, activity: svc.activity || null })
    setBusy(false)
    if (error) return setErr(error.message)
    onRekey(`${task.project_id}|${svc.phase_id || null}|${svc.role_label || null}|${svc.activity || null}`)
    setMsg('Type of service updated.'); announceTimeChange()
  }
  const [msg, setMsg] = useState(''); const [err, setErr] = useState(''); const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(''); const [noteId, setNoteId] = useState<string | null>(null)
  const today = iso(new Date())
  useEffect(() => { // the latest entry today for this task: its note is the one you edit here
    let live = true
    supabase.from('time_entries').select('id, note, phase_id, role_label, activity, created_at').eq('profile_id', me).eq('work_date', today).eq('project_id', task.project_id)
      .order('created_at', { ascending: false }).then(({ data }) => {
        if (!live) return
        const hit = ((data ?? []) as { id: string; note: string | null; phase_id: string | null; role_label: string | null; activity: string | null }[])
          .find((e) => e.phase_id === task.phase_id && e.role_label === task.role_label && e.activity === task.activity)
        setNoteId(hit?.id ?? null); setNote(hit?.note ?? '')
      })
    return () => { live = false }
  }, [task.key]) // eslint-disable-line react-hooks/exhaustive-deps
  const add = async (min: number) => {
    setBusy(true); setErr(''); setMsg('')
    const { error } = await supabase.from('time_entries').insert({ profile_id: me, project_id: task.project_id, phase_id: task.phase_id, role_label: task.role_label, activity: task.activity, work_date: today, minutes: min })
    setBusy(false)
    if (error) return setErr(error.message)
    setMsg(`Added ${min >= 60 ? `${min / 60} hr` : `${min} min`}.`); announceTimeChange(); api.refreshRecent()
  }
  const saveNote = async () => {
    setBusy(true); setErr(''); setMsg('')
    const r = noteId ? await supabase.from('time_entries').update({ note: note.trim() || null }).eq('id', noteId)
      : await supabase.from('time_entries').insert({ profile_id: me, project_id: task.project_id, phase_id: task.phase_id, role_label: task.role_label, activity: task.activity, work_date: today, minutes: 0, note: note.trim() || null })
    setBusy(false)
    if (r.error) return setErr(r.error.message)
    setMsg('Note saved.'); announceTimeChange()
  }
  return (
    <div className="stack" style={{ padding: 18, gap: 12 }}>
      <div className="row between" style={{ flexWrap: 'nowrap', alignItems: 'flex-start' }}>
        <div style={{ minWidth: 0 }}>
          <span className="tag" style={{ background: oh ? '#6b7280' : sectorColor(task.projects?.sector ?? null) }}>{oh ? 'OH' : task.projects?.number}</span>
          <h2 style={{ fontSize: 19, margin: '6px 0 2px' }}>{oh ? (task.activity || 'Overhead') : task.projects?.name}</h2>

        </div>
        <button type="button" className="linkbtn" aria-label="Close" onClick={onClose}>✕</button>
      </div>
      <p style={{ margin: 0 }}>Today so far: <strong className="num">{hm(task.minutes)}</strong></p>
      <fieldset className="ts-svc"><legend className="l">Type of service</legend>
        {!oh && <div><label className="sr" htmlFor="ts-ph">Phase</label><select id="ts-ph" className="input" value={svc.phase_id} onChange={(e) => setSvc({ ...svc, phase_id: e.target.value })}>
          <option value="">{svcProj && (svcProj.phases ?? []).length === 0 ? 'No phases set up' : 'Phase'}</option>
          {(svcProj?.phases ?? []).map((x) => <option key={x.id} value={x.id}>{x.code} · {phaseLabel(x)}</option>)}</select></div>}
        <div className="tm-pair">
          <div><label className="sr" htmlFor="ts-r">Role</label><select id="ts-r" className="input" value={svc.role_label} onChange={(e) => setSvc({ ...svc, role_label: e.target.value })}><option value="">Role</option>{roles.map((x) => <option key={x}>{x}</option>)}</select></div>
          <div><label className="sr" htmlFor="ts-a">Activity</label><select id="ts-a" className="input" value={svc.activity} onChange={(e) => setSvc({ ...svc, activity: e.target.value })}><option value="">{oh ? 'Overhead type' : 'Activity'}</option>{(oh ? OVERHEAD : ACTIVITIES).map((x) => <option key={x}>{x}</option>)}</select></div>
        </div>
        {svcChanged && <button type="button" className="btn small" disabled={busy} onClick={saveSvc} style={{ alignSelf: 'flex-end' }}>Save type of service</button>}
      </fieldset>
      <div>
        <p className="l" style={{ margin: '0 0 6px', fontWeight: 700, fontSize: 14 }}>Add time</p>
        <div className="row" style={{ gap: 6, flexWrap: 'nowrap' }}>
          {([[15, '+15 min'], [30, '+30 min'], [60, '+1 hr']] as const).map(([m, l]) => <button key={m} type="button" className="btn small secondary" style={{ flex: 1 }} disabled={busy} onClick={() => add(m)}>{l}</button>)}
        </div>
      </div>
      <div><label className="l" htmlFor="ts-note">Note on today’s time</label>
        <textarea id="ts-note" className="input" rows={3} value={note} onChange={(e) => setNote(e.target.value)} placeholder="What you worked on (optional)" style={{ background: '#f6f5f2', border: 0 }} />
        <div className="row between" style={{ marginTop: 6 }}><a href="#/time" className="linkbtn" onClick={onClose}>Open timesheet</a>
          <button type="button" className="btn small secondary" disabled={busy} onClick={saveNote}>Save note</button></div></div>
      {msg && <p className="ok" role="status" style={{ margin: 0 }}>{msg}</p>}
      {err && <p className="err" role="alert" style={{ margin: 0 }}>{err}</p>}
      <button type="button" className="btn" disabled={api.busy} onClick={onPlay}>▶ Start timer from {hm(task.minutes)}</button>
    </div>
  )
}
