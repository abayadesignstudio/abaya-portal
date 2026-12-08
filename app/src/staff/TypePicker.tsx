import { useEffect, useRef, useState } from 'react'

// Project type(s) for the agreement: one, two or all three. Stored as comma-separated codes, e.g. "S,FO".
/** Project categories (the database's project_category list). */
export const TYPE_OPTIONS: [string, string][] = [['S', 'Shell'], ['FO', 'Interior Finish-Out'], ['CON', 'Consultation']]
/** Agreement cover types: the categories plus wording-only types, each filed under a category on the project. */
export const AGREEMENT_TYPES: [string, string][] = [['S', 'Shell'], ['FO', 'Interior Finish-Out'], ['PFO', 'Partial Interior Finish-Out'], ['CON', 'Consultation']]
const FILED_AS: Record<string, string> = { PFO: 'FO' }
const codesIn = (v: string | undefined, opts: [string, string][]) => (v ?? '').split(',').map((x) => x.trim()).filter((x) => opts.some(([c]) => c === x))
/** project categories for a type value (agreement-only types map to their category) */
export const typeCodes = (v: string | undefined) => [...new Set(codesIn(v, AGREEMENT_TYPES).map((c) => FILED_AS[c] ?? c))].filter((c) => TYPE_OPTIONS.some(([k]) => k === c))
export const typeNames = (v: string | undefined) => AGREEMENT_TYPES.filter(([c]) => codesIn(v, AGREEMENT_TYPES).includes(c)).map(([, n]) => n).join(', ')

export default function TypePicker({ id, value, onChange, options = TYPE_OPTIONS }: { id: string; value: string; onChange: (v: string) => void; options?: [string, string][] }) {
  const [open, setOpen] = useState(false)
  const box = useRef<HTMLDivElement>(null)
  const sel = codesIn(value, options)
  useEffect(() => {
    if (!open) return
    const close = (e: Event) => { if (!box.current?.contains(e.target as Node)) setOpen(false) }
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false) }
    document.addEventListener('mousedown', close); document.addEventListener('keydown', key)
    return () => { document.removeEventListener('mousedown', close); document.removeEventListener('keydown', key) }
  }, [open])
  const toggle = (c: string) => {
    const next = sel.includes(c) ? sel.filter((x) => x !== c) : [...sel, c]
    onChange(options.map(([k]) => k).filter((k) => next.includes(k)).join(','))
  }
  return (
    <div ref={box} style={{ position: 'relative' }}>
      <button id={id} type="button" className="input ag-typebtn" aria-haspopup="true" aria-expanded={open} onClick={() => setOpen(!open)}>
        <span>{sel.length ? sel.join(', ') : 'Choose…'}</span><span aria-hidden="true">▾</span>
      </button>
      {open && (
        <div className="ag-typemenu" role="group" aria-label="Project type">
          {options.map(([c, n]) => (
            <label key={c}><input type="checkbox" checked={sel.includes(c)} onChange={() => toggle(c)} /> {n} ({c})</label>
          ))}
        </div>)}
    </div>
  )
}
