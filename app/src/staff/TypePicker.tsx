import { useEffect, useRef, useState } from 'react'
import { supabase } from '../lib/supabase'

// Project type(s) for the agreement: one, two or all three. Stored as comma-separated codes, e.g. "S,FO".
/** Project categories (the database's project_category list). */
export const TYPE_OPTIONS: [string, string][] = [['S', 'Shell'], ['FO', 'Interior Finish-Out'], ['CON', 'Consultation']]
/** Agreement cover types added in Settings: each is saved on a project as its "filed" category. */
export type AgreementType = { code: string; name: string; filed: string }
export const DEFAULT_AGREEMENT_TYPES: AgreementType[] = [{ code: 'PFO', name: 'Partial Interior Finish-Out', filed: 'FO' }]
let custom: AgreementType[] = DEFAULT_AGREEMENT_TYPES
const listeners = new Set<() => void>()
/** Loads the firm's agreement types (Settings → Agreement types). Keeps the defaults if they can't be read. */
export async function loadAgreementTypes() {
  const { data, error } = await supabase.from('firm_settings').select('agreement_types').eq('id', 1).maybeSingle()
  const list = (data as { agreement_types?: AgreementType[] } | null)?.agreement_types
  if (!error && Array.isArray(list)) { custom = list.filter((t) => t && t.code && t.name); listeners.forEach((f) => f()) }
}
export function setAgreementTypesCache(list: AgreementType[]) { custom = list; listeners.forEach((f) => f()) }
const allTypes = (): [string, string][] => [...TYPE_OPTIONS, ...custom.filter((t) => !TYPE_OPTIONS.some(([c]) => c === t.code)).map((t): [string, string] => [t.code, t.name])]
/** Type options for an agreement's cover: the project categories plus the firm's added types. */
export function useAgreementTypes() {
  const [, bump] = useState(0)
  useEffect(() => { const f = () => bump((n) => n + 1); listeners.add(f); void loadAgreementTypes(); return () => { listeners.delete(f) } }, [])
  return allTypes()
}
const codesIn = (v: string | undefined, opts: [string, string][]) => (v ?? '').split(',').map((x) => x.trim()).filter((x) => opts.some(([c]) => c === x))
/** project categories for a type value (added types map to the category they're filed as) */
export const typeCodes = (v: string | undefined) => [...new Set(codesIn(v, allTypes()).map((c) => custom.find((t) => t.code === c)?.filed ?? c))].filter((c) => TYPE_OPTIONS.some(([k]) => k === c))
/** the type codes picked, as saved on a project's types (agreement-only types included) */
export const typeList = (v: string | undefined) => codesIn(v, allTypes())
/** a project's types for display / pickers: its own type list, else its categories */
export const projectTypeValue = (p: { types?: string[] | null; categories?: string[] | null; category?: string | null }) =>
  (p.types?.length ? p.types : p.categories?.length ? p.categories : p.category ? [p.category] : []).join(',')
/** "Name (S, PFO)" → "Name": drops a trailing suffix made only of type codes or Shell / Finish-Out words */
export function stripTypeSuffix(name: string) {
  const known = new Set([...allTypes().map(([c]) => c.toLowerCase()), 'shell', 'finish-out', 'finish out', 'fo', 's'])
  const m = /^(.*?)\s*\(([^()]*)\)\s*$/.exec(name)
  if (!m) return name.trim()
  return m[2].split(/[,/+]/).map((x) => x.trim().toLowerCase()).every((x) => known.has(x)) ? m[1].trim() : name.trim()
}
/** the name a project shows (the database adds this suffix): base + " (S, PFO)"; Consultation adds none */
export const nameWithTypes = (base: string, types: string) => {
  const codes = typeList(types).filter((c) => c !== 'CON')
  return base.trim() + (codes.length ? ` (${codes.join(', ')})` : '')
}
export const typeName = (c: string) => allTypes().find(([k]) => k === c)?.[1] ?? c
export const typeNames = (v: string | undefined) => allTypes().filter(([c]) => codesIn(v, allTypes()).includes(c)).map(([, n]) => n).join(', ')

export default function TypePicker({ id, value, onChange, options: given }: { id: string; value: string; onChange: (v: string) => void; options?: [string, string][] }) {
  const all = useAgreementTypes()
  const options = given ?? all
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
