// iPhone-style form pieces for the phone app: a bottom sheet, inset grouped rows, a switch,
// and a full-width project picker (number in its sector's pill colour). Styles: ios-form.css.
import { useEffect, useMemo, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { SECTOR_COLOR } from '../lib/supabase'
import './ios-form.css'

export const isPhone = () => typeof document !== 'undefined' && document.body.classList.contains('phone')

/** A sheet that slides up from the bottom and covers most of the screen. */
export function IosSheet({ label, onClose, children, half }: { label: string; onClose: () => void; children: React.ReactNode; half?: boolean }) {
  const close = useRef(onClose); close.current = onClose
  // swipe down to close: drag from the handle or header anywhere, or from the content when it's scrolled to the top
  const sheet = useRef<HTMLDivElement>(null)
  const drag = useRef<{ y: number; dy: number; on: boolean } | null>(null)
  const onStart = (e: React.TouchEvent) => {
    const t = e.target as HTMLElement, sc = t.closest('.ios-scroll') as HTMLElement | null
    if (t.closest('input, textarea, select') || (sc && sc.scrollTop > 0)) return
    drag.current = { y: e.touches[0].clientY, dy: 0, on: false }
  }
  const onMove = (e: React.TouchEvent) => {
    const d = drag.current; if (!d || !sheet.current) return
    const raw = e.touches[0].clientY - d.y
    d.dy = Math.max(0, raw)
    if (Math.abs(raw) > 6) d.on = true
    // past the top it rubber-bands: ~0.5x the finger at first, stiffer the further it goes
    const y = raw >= 0 ? raw : -24 * (1 - Math.exp(raw / 48))
    if (d.on) { sheet.current.style.transition = 'none'; sheet.current.style.transform = `translateY(${y}px)` }
  }
  const onEnd = () => {
    const d = drag.current, el = sheet.current; drag.current = null
    if (!d || !el || !d.on) return
    el.style.transition = 'transform .25s cubic-bezier(.22,1,.36,1)'
    if (d.dy > Math.min(140, el.offsetHeight * .25)) { el.style.transform = 'translateY(100%)'; setTimeout(() => close.current(), 200) }
    else el.style.transform = ''
  }
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') close.current() }
    document.addEventListener('keydown', key); document.body.style.overflow = 'hidden'
    return () => { document.removeEventListener('keydown', key); document.body.style.overflow = '' }
  }, [])
  return createPortal(<>
    <div className="ios-scrim" onClick={onClose} />
    <div ref={sheet} className={'ios-sheet' + (half ? ' half' : '')} role="dialog" aria-modal="true" aria-label={label} onTouchStart={onStart} onTouchMove={onMove} onTouchEnd={onEnd} onTouchCancel={onEnd}>
      <div className="ios-grab" aria-hidden="true" />
      {children}
    </div>
  </>, document.body)
}

/** Cancel · Title · Add, the header of a sheet. The right button submits the form it sits in. */
export function IosNav({ title, onCancel, done = 'Add', busy, disabled }: { title: string; onCancel: () => void; done?: string; busy?: boolean; disabled?: boolean }) {
  return <div className="ios-nav">
    <button type="button" className="ios-navbtn" onClick={onCancel}>Cancel</button>
    <h2>{title}</h2>
    <button type="submit" className="ios-navbtn strong" disabled={busy || disabled}>{busy ? 'Saving…' : done}</button>
  </div>
}

export function IosGroup({ children, label }: { children: React.ReactNode; label?: string }) {
  return <div className="ios-sec">{label && <h3 className="ios-sec-h">{label}</h3>}<div className="ios-group">{children}</div></div>
}

/** One row: a label on the left and its control (or value) on the right. */
export function IosRow({ label, children, htmlFor }: { label: string; children?: React.ReactNode; htmlFor?: string }) {
  return <div className="ios-row"><label className="ios-lab" htmlFor={htmlFor}>{label}</label><div className="ios-val">{children}</div></div>
}

export function IosSwitch({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return <button type="button" role="switch" aria-checked={checked} aria-label={label} className={'ios-switch' + (checked ? ' on' : '')} onClick={() => onChange(!checked)}><span /></button>
}

export function IosSegments<K extends string>({ value, options, onChange, label }: { value: K; options: [K, string][]; onChange: (k: K) => void; label: string }) {
  return <div className="ios-seg" role="group" aria-label={label} style={{ gridTemplateColumns: `repeat(${options.length},minmax(0,1fr))` }}>
    {options.map(([k, l]) => <button key={k} type="button" aria-pressed={value === k} onClick={() => onChange(k)}>{l}</button>)}
  </div>
}

type P = { id: string; number: string; name: string; sector?: string | null }
export const pillColor = (p?: P | null) => (p?.sector && SECTOR_COLOR[p.sector]) || '#6b7280'
export const Pill = ({ p }: { p: P }) => <span className="ios-pill" style={{ background: pillColor(p) }}>{p.number}</span>

const RECENT = 'abaya:recent-projects'
const recentIds = (): string[] => { try { return JSON.parse(localStorage.getItem(RECENT) ?? '[]') } catch { return [] } }
const remember = (id: string) => { try { localStorage.setItem(RECENT, JSON.stringify([id, ...recentIds().filter((x) => x !== id)].slice(0, 5))) } catch { /* private mode */ } }

/** The Project row of a form; tapping it opens the full-width picker. */
export function IosProjectRow({ projects, value, onChange, required, label = 'Project' }: { projects: P[]; value: string; onChange: (id: string) => void; required?: boolean; label?: string }) {
  const [open, setOpen] = useState(false)
  const sel = projects.find((p) => p.id === value)
  return <>
    <button type="button" className="ios-row ios-tap" onClick={() => setOpen(true)} aria-haspopup="dialog">
      <span className="ios-lab">{label}</span>
      <span className="ios-val">{sel ? <><Pill p={sel} /><span className="ios-ell">{sel.name}</span></> : <span className="ios-dim">{required ? 'Choose' : 'None'}</span>}<span className="ios-chev" aria-hidden="true">›</span></span>
    </button>
    {open && <ProjectPicker projects={projects} value={value} allowNone={!required} onClose={() => setOpen(false)} onPick={(id) => { if (id) remember(id); onChange(id); setOpen(false) }} />}
  </>
}

export function ProjectPicker({ projects, value, allowNone, onPick, onClose }: { projects: P[]; value: string; allowNone?: boolean; onPick: (id: string) => void; onClose: () => void }) {
  const [q, setQ] = useState('')
  const list = projects.filter((p) => p.number !== 'OH')
  const found = useMemo(() => { const s = q.trim().toLowerCase(); return s ? list.filter((p) => `${p.number} ${p.name}`.toLowerCase().includes(s)) : list }, [q, list])
  const recent = q ? [] : recentIds().map((id) => list.find((p) => p.id === id)).filter((p): p is P => !!p)
  const row = (p: P) => <button key={p.id} type="button" className="ios-row ios-tap ios-prow" onClick={() => onPick(p.id)} aria-pressed={p.id === value}>
    <Pill p={p} /><span className="ios-ell" style={{ flex: 1 }}>{p.name}</span>
    {p.id === value && <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" className="ios-check" role="img" aria-label="Selected"><path d="M5 12.5l4.5 4.5L19 7" /></svg>}
  </button>
  return createPortal(<>
    <div className="ios-scrim top" onClick={onClose} />
    <div className="ios-sheet top" role="dialog" aria-modal="true" aria-label="Choose a project">
      <div className="ios-grab" aria-hidden="true" />
      <div className="ios-nav"><button type="button" className="ios-navbtn" onClick={onClose}>Cancel</button><h2>Project</h2><span /></div>
      <label className="ios-search"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" aria-hidden="true"><circle cx="11" cy="11" r="7" /><path d="M20 20l-4-4" /></svg>
        <span className="sr">Search projects</span><input autoFocus={false} placeholder="Search by number or name" value={q} onChange={(e) => setQ(e.target.value)} /></label>
      <div className="ios-scroll">
        {allowNone && !q && <IosGroup><button type="button" className="ios-row ios-tap" onClick={() => onPick('')}><span className="ios-dim" style={{ flex: 1, textAlign: 'left' }}>No project</span>{!value && <span className="ios-check" aria-label="Selected">✓</span>}</button></IosGroup>}
        {recent.length > 0 && <IosGroup label="Recent">{recent.map(row)}</IosGroup>}
        <IosGroup label={q ? `${found.length} found` : 'All projects'}>{found.length ? found.map(row) : <div className="ios-row"><span className="ios-dim">No project matches “{q}”.</span></div>}</IosGroup>
      </div>
    </div>
  </>, document.body)
}
