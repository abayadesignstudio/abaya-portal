import { createContext, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { syncPctPhases, agreementCodes } from '../lib/fees'

/** Phases already in another published or signed agreement on the same project (agreements go one at a time). */
const HeldCtx = createContext<{ codes: string[]; titles: string[] }>({ codes: [], titles: [] })
/** the project this agreement is linked to (for the Budget consultants link) */
const ProjCtx = createContext<string | null>(null)
const r2 = (n: number) => Math.round(n * 100) / 100
import { supabase } from '../lib/supabase'
import { useAuth } from '../lib/auth'
import { STANDARD, PHN, OPEN_CLAUSES, newDoc, phaseRows, numberedPhases, ABBR_DICT, FIRM_LEGAL_NAME, FIRM_NAME_BEFORE_2026_12, type DocState, type Clause } from '../lib/agreementTemplate'
import LogoField, { loadFirmLogo } from './LogoField'
import FillablePanel from './FillablePanel'
import SignatureField from './SignatureField'
import TypePicker, { typeNames, useAgreementTypes } from './TypePicker'
import ProjectLink from './ProjectLink'
import { measureLayout } from './fillablePdf'
import { agreementFileName, printFileName } from '../lib/printTitle'
import { buildPages, buildPrintPages, removePrintPages, sectionStartPages, sourceDoc } from './printPages'
import '@fontsource/lato/700.css'
import '@fontsource/lato/700-italic.css'
import './agreement.css'
import RowMenu from '../components/RowMenu'
import AgreementNotes from './AgreementNotes'
import { SignedCopyLink } from '../components/SignedCopy'

// ---------- helpers
const W = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve']
const TEENS = ['ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen']
const TENS = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety']
/** 0–9999 in words: 60 → "sixty", 125 → "one hundred twenty-five" */
const spell = (k: number): string => {
  if (k < 10) return W[k]
  if (k < 20) return TEENS[k - 10]
  if (k < 100) return TENS[Math.floor(k / 10)] + (k % 10 ? '-' + W[k % 10] : '')
  if (k < 1000) return W[Math.floor(k / 100)] + ' hundred' + (k % 100 ? ' ' + spell(k % 100) : '')
  if (k < 10000) return W[Math.floor(k / 1000)] + ' thousand' + (k % 1000 ? ' ' + spell(k % 1000) : '')
  return String(k)
}
/** "sixty (60)". Text that isn't a plain number prints as typed. */
const words = (n: number | string, v2 = false) => {
  if (!v2) { const k = Math.round(+n || 0); return (W[k] || String(k)) + ' (' + k + ')' } // agreements last edited before Dec 8, 2026
  const t = String(n ?? '').trim()
  if (t && !/^\d+(\.\d+)?$/.test(t)) return t
  const k = Math.round(+t || 0); return spell(k) + ' (' + k + ')'
}
const money = (n: number | string) => '$ ' + (+n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const autoName = (d: DocState) => (d.v.projName ? `${d.v.projName} — Proposal` : 'Untitled proposal')
/** Weight of the document's divider rules (header, TOC, section headings, signature block). */
const RULE = '2px solid #000'
const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday']
const MON = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']
const longDateOf = (v: string) => { const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v || ''); if (!m) return ''; const d = new Date(+m[1], +m[2] - 1, +m[3]); return `${DAYS[d.getDay()]}, ${MON[d.getMonth()]} ${d.getDate()}, ${d.getFullYear()}` }
/** Outline → document: scroll the agreement to a section (0 = cover) or clause, using the copy that's on screen. */
const scrollDoc = (sec: number, cl?: string) => window.requestAnimationFrame(() => {
  const pick = (sel: string) => [...document.querySelectorAll<HTMLElement>(sel)].find((el) => el.offsetParent !== null && !el.closest('.ag-out'))
  const el = (cl && pick(`[data-cl="${cl}"]`)) || (sec > 0 ? pick(`[data-sec="${sec}"]`) : pick('.ag-doc'))
  el?.scrollIntoView({ behavior: 'smooth', block: 'start' })
})
const lines = (t: string) => (t || '').split('\n').map((x) => x.trim()).filter(Boolean)
/** paragraphs of a free-text field: one per line; a blank line between them prints as an empty line */
const paras = (t: string) => { const a = (t || '').replace(/\r/g, '').split('\n').map((x) => x.trim()); while (a.length && !a[0]) a.shift(); while (a.length && !a[a.length - 1]) a.pop(); return a.map((x) => x || '\u00a0') }
const RED = '#c4161c', BLUE = '#0b4f8a'

type Run = { t: string; k: 'same' | 'add' | 'del' }
/** br2: line breaks are kept exactly as typed (agreements edited from Dec 8, 2026). Older agreements keep their original layout. */
const tok = (t: string, br2 = false) => (br2 ? t.replace(/\r/g, '').split(/(\n|[^\S\n]+)/) : t.split(/(\n|\s+)/)).filter((x) => x !== '')
function diff(a: string, b: string, br2 = false): Run[] {
  const A = tok(a, br2), B = tok(b, br2), n = A.length, m = B.length
  const L: number[][] = Array.from({ length: n + 1 }, () => new Array(m + 1).fill(0))
  for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) L[i][j] = A[i] === B[j] ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1])
  const out: Run[] = []
  const push = (t: string, k: Run['k']) => { const last = out[out.length - 1]; if (last && last.k === k && t !== '\n' && last.t !== '\n') last.t += t; else out.push({ t, k }) }
  let i = 0, j = 0
  while (i < n && j < m) { if (A[i] === B[j]) { push(A[i], 'same'); i++; j++ } else if (L[i + 1][j] >= L[i][j + 1]) push(A[i++], 'del'); else push(B[j++], 'add') }
  while (i < n) push(A[i++], 'del'); while (j < m) push(B[j++], 'add')
  return out
}

type SigRow = { signer_name: string; signer_title: string | null; signer_email: string; signature: string; initials_img: string; initials: Record<string, string>; signed_at: string; ip: string | null; user_agent: string | null; doc_hash: string; method: string }
type UI = { fillable: boolean; pages: boolean; mode: 'draft' | 'final'; check: boolean; openSec: number; openCl: string; editing: string; draft: string; draftTitle: string; addFor: string; nTitle: string; nBody: string; newSecTitle: string; exNew: string }
const UI0: UI = { fillable: false, pages: false, mode: 'draft', check: false, openSec: 0, openCl: '', editing: '', draft: '', draftTitle: '', addFor: '', nTitle: '', nBody: '', newSecTitle: '', exNew: '' }

type CView = Clause & { stdTitle: string; num: string; sec: number; cur: string; added: boolean; customIdx?: number; off: boolean; modified: boolean; missing: string[]; locked?: boolean; unlocked?: boolean }
type SView = { n: number; title: string; initial?: boolean; clauses: CView[] }

/** Builds the document model (sections with current text, issues, report) from the saved state. */
export function build(doc: DocState) {
  const v = doc.v
  const onCount = phaseRows(doc).filter((r) => r.p.on).length
  const fee = +v.fee || 0
  const FP: Record<string, [string | null, string]> = {
    'Project name': ['projName', v.projName], 'Project address': ['projAddr', v.projAddr], 'Consultants': ['consultants', v.consultants],
    'Number of phases': [null, onCount ? words(onCount, doc.br === 2) + (onCount === 1 ? ' phase' : ' phases') : ''],
    'Days fee is valid': ['validity', v.validity ? words(v.validity, doc.br === 2) : ''], 'Total fee': [null, fee ? money(fee) : ''],
  }
  const secs: SView[] = STANDARD.map((s) => ({ n: s.n, title: s.title, initial: s.initial, clauses: [] as CView[] }))
  const missingIn = (txt: string) => (txt.match(/\{[^}]+\}/g) || []).map((x) => x.slice(1, -1)).filter((l) => FP[l] && !FP[l][1])
  STANDARD.forEach((s, si) => s.clauses.forEach((c) => {
    const standard = doc.terms !== 'custom' && !OPEN_CLAUSES.has(c.id) // general terms: firm standard wording
    const unlocked = standard && !!doc.unlocked?.includes(c.id) // opened for this agreement only
    const locked = standard && !unlocked
    const off = !locked && !!doc.off[c.id]
    if (doc.br === 2) c = { ...c, std: c.std.replace(/\n/g, '\n\n') } // line-for-line: paragraphs are separated by a blank line
    const cur = !locked && doc.edits[c.id] !== undefined ? doc.edits[c.id] : c.std
    const t = !locked && doc.titles?.[c.id] !== undefined ? doc.titles[c.id] : c.title
    secs[si].clauses.push({ ...c, title: t, stdTitle: c.title, locked, unlocked, num: c.num ?? c.id, sec: s.n, cur, added: false, off, modified: !locked && ((doc.edits[c.id] !== undefined && doc.edits[c.id] !== c.std) || t !== c.title), missing: off ? [] : missingIn(t + ' ' + cur) })
  }))
  doc.custom.forEach((c, i) => {
    let sec = secs.find((x) => String(x.n) === String(c.sec))
    if (!sec) { sec = { n: secs.length + 1, title: (c.secTitle || c.title).toUpperCase(), clauses: [] }; secs.push(sec) }
    const top = sec.clauses.filter((x) => !x.sub).length
    const id = 'x' + i
    const off = !!doc.off[id]
    sec.clauses.push({ id, title: c.title.replace(/\.?$/, '.'), stdTitle: c.title, std: '', kind: 'text', sub: false, num: `${sec.n}.${top + 1}`, sec: sec.n, cur: c.body, added: true, customIdx: i, off, modified: false, missing: off ? [] : missingIn(c.body) })
  })
  const pctSum = doc.pay.reduce((a, p) => a + (+p.pct || 0), 0)
  const issues: { t: string; sec: number; cl: string }[] = []
  if (!longDateOf(v.date)) issues.push({ t: 'Cover — agreement date', sec: 0, cl: '' })
  if (!v.ownerName) issues.push({ t: 'Cover — Owner name', sec: 0, cl: '' })
  secs.forEach((s) => s.clauses.forEach((c) => c.missing.forEach((l) => issues.push({ t: `${c.num} — fill in “${l}”`, sec: s.n, cl: c.id }))))
  if (!onCount) issues.push({ t: '2.11 — no phase selected', sec: 2, cl: '2.11' })
  if (Math.abs(pctSum - 100) >= 0.01) issues.push({ t: `6.2 — payments add up to ${Math.round(pctSum * 100) / 100}%, not 100%`, sec: 6, cl: '6.2' })
  if (doc.split) {
    const on = phaseRows(doc).filter((r) => r.p.on).map((r) => r.key)
    const ss = Math.round(on.reduce((a, k) => a + (+(doc.split?.[k] ?? 0) || 0), 0) * 100) / 100
    if (Math.abs(ss - 100) >= 0.01) issues.push({ t: `6.2 — fee by phase adds up to ${ss}%, not 100%`, sec: 6, cl: '6.2' })
  }
  if (!fee) issues.push({ t: '6.2 — total fee is $0', sec: 6, cl: '6.2' })
  const changes = secs.flatMap((s) => s.clauses).filter((c) => c.off || c.modified || c.added)
  return { secs, FP, fee, pctSum, issues, changes, onCount }
}

export default function AgreementEditor() {
  const { id } = useParams()
  const nav = useNavigate()
  const { profile, session } = useAuth()
  const autoTitle = useRef(true)
  const [held, setHeld] = useState<{ codes: string[]; titles: string[] }>({ codes: [], titles: [] })
  const [row, setRow] = useState<{ id: string; title: string; status: string; project_id: string | null; client_id: string | null; doc_hash?: string | null; sent_at?: string | null; signed_at?: string | null; signed_copy?: string | null; paper_signer?: string | null } | null>(null)
  useEffect(() => {
    const pid = row?.project_id, me = row?.id
    if (!pid) { setHeld({ codes: [], titles: [] }); return }
    supabase.from('agreements').select('id, title, status, doc').eq('project_id', pid).in('status', ['sent', 'signed']).then(({ data }) => {
      const others = ((data ?? []) as { id: string; title: string; doc: DocState }[]).filter((x) => x.id !== me)
      setHeld({ codes: [...new Set(others.flatMap((x) => agreementCodes({ split: x.doc.split ?? null, ph: x.doc.ph, xph: x.doc.xph })))], titles: others.map((x) => x.title) })
    })
  }, [row?.project_id, row?.id])
  const [sig, setSig] = useState<SigRow | null>(null)
  const [doc, setDoc] = useState<DocState | null>(null)
  const [ui, setUi] = useState<UI>(UI0)
  const [askPublish, setAskPublish] = useState(false)
  const [err, setErr] = useState('')
  const [saved, setSaved] = useState<'saved' | 'saving' | 'unsaved'>('saved')
  const loaded = useRef(false)
  const patchUi = (p: Partial<UI>) => setUi((u) => ({ ...u, ...p }))

  // load, or create when the route is /proposals/new
  useEffect(() => {
    let live = true
    loaded.current = false
    ;(async () => {
      if (id === 'new') {
        const d = newDoc()
        const { data, error } = await supabase.from('agreements').insert({ title: 'Untitled proposal', doc: d, total_fee: 0, created_by: profile?.id }).select('id').single()
        if (error) return setErr(error.message)
        nav('/proposals/' + (data as { id: string }).id, { replace: true }); return
      }
      const { data, error } = await supabase.from('agreements').select('id, title, status, project_id, client_id, doc, doc_hash, sent_at, signed_at, signed_copy, paper_signer, updated_at').eq('id', id!).single()
      if (!live) return
      if (error) return setErr(error.message)
      const r = data as { id: string; title: string; status: string; project_id: string | null; client_id: string | null; doc: DocState; updated_at?: string | null }
      seen.current = r.updated_at ?? null
      const d = r.doc && r.doc.v ? r.doc : newDoc()
      // The name follows the project name only while nobody has set it by hand (Rename, Duplicate).
      autoTitle.current = r.title === autoName(d) || r.title === 'Untitled proposal'
      if (r.status === 'signed') { const { data: sg } = await supabase.from('agreement_signatures').select('*').eq('agreement_id', r.id).maybeSingle(); if (live) setSig(sg as SigRow | null) }
      if (r.status === 'draft' && !d.v.firmName) d.v.firmName = FIRM_LEGAL_NAME // drafts take the current legal name; sent and signed keep theirs
      if (r.status === 'draft' && !d.v.cMult) { // consultants' additional services: start from the firm's default multiplier
        const { data: fs } = await supabase.from('firm_settings').select('consultant_multiplier').eq('id', 1).maybeSingle()
        d.v.cMult = String(Number((fs as { consultant_multiplier?: number } | null)?.consultant_multiplier) || 1.15)
      }
      if (!live) return
      setRow(r); setDoc(d); setTimeout(() => { loaded.current = true })
    })()
    return () => { live = false }
  }, [id, nav, profile?.id])

  const model = useMemo(() => (doc ? build(doc) : null), [doc])

  // autosave: debounced while typing, flushed immediately when leaving the page or closing the tab
  const pending = useRef<{ id: string; values: Record<string, unknown> } | null>(null)
  /** the agreement's updated_at as this editor last saw it: a save only lands if nobody (e.g. the Budget link) changed it since */
  const seen = useRef<string | null>(null)
  /** a doc just taken from the server: don't save it straight back */
  const skipSave = useRef(false)
  const rowRef = useRef(row); rowRef.current = row
  const lastFee = useRef<number | null>(null)
  const token = useRef<string | undefined>(undefined)
  token.current = session?.access_token
  const payload = (d: DocState, current: string) => {
    const title = autoTitle.current ? autoName(d) : current
    return { doc: d, title, total_fee: +d.v.fee || 0, updated_at: new Date().toISOString() }
  }
  const flushNow = async () => {
    const p = pending.current; if (!p) return
    pending.current = null; setSaved('saving')
    const save = (values: Record<string, unknown>) => {
      const q = supabase.from('agreements').update(values).eq('id', p.id)
      return (seen.current ? q.eq('updated_at', seen.current) : q).select('updated_at')
    }
    let { data: rows, error } = await save(p.values)
    if (!error && seen.current && !(rows ?? []).length) {
      // changed elsewhere since we loaded it (phases or consultants on the Budget): keep our edits, take the linked parts, save again
      const { data: srv } = await supabase.from('agreements').select('doc, updated_at, status').eq('id', p.id).single()
      if (srv && (srv as { status: string }).status === 'draft') {
        const merged = mergeLinked(p.values.doc as DocState, (srv as { doc: DocState }).doc)
        seen.current = (srv as { updated_at: string }).updated_at
        const values = { ...p.values, doc: merged, total_fee: +merged.v.fee || 0 }
        ;({ data: rows, error } = await save(values))
        if (!error) { skipSave.current = true; setDoc(merged) }
      }
    }
    if (error) { setErr(error.message); setSaved('unsaved'); if (!pending.current) pending.current = p; return }
    if (rows?.[0]) seen.current = (rows[0] as { updated_at: string }).updated_at
    // the save may have made the database re-derive the agreement from the project's phases: take that version if nothing new is pending
    void supabase.from('agreements').select('doc, updated_at').eq('id', p.id).single().then(({ data }) => {
      const srv = data as { doc: DocState; updated_at: string } | null
      if (!srv || pending.current || srv.updated_at === seen.current) return
      seen.current = srv.updated_at; skipSave.current = true; setDoc((cur) => (cur ? mergeLinked(cur, srv.doc) : srv.doc))
    })
    if (!pending.current) setSaved('saved')
    setRow((r) => (r && r.id === p.id ? { ...r, title: p.values.title as string } : r))
    // a linked project's percentage phases follow this agreement's fee
    if (rowRef.current?.project_id && p.values.total_fee !== lastFee.current) { lastFee.current = p.values.total_fee as number; syncPctPhases(rowRef.current.project_id).catch(() => {}) }
  }
  // Page is going away: the request must outlive it, so use fetch keepalive (body limit ~64 KB).
  const flushOnExit = () => {
    const p = pending.current; if (!p || !token.current) return false
    const body = JSON.stringify(p.values)
    if (body.length > 60000) return false
    pending.current = null
    fetch(`${import.meta.env.VITE_SUPABASE_URL}/rest/v1/agreements?id=eq.${p.id}`, {
      method: 'PATCH', keepalive: true, body,
      headers: { 'Content-Type': 'application/json', apikey: import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${token.current}`, Prefer: 'return=minimal' },
    }).catch(() => {})
    return true
  }
  useEffect(() => {
    if (!doc || !row || !loaded.current || row.status !== 'draft') return // published agreements are locked
    if (skipSave.current) { skipSave.current = false; return }
    pending.current = { id: row.id, values: payload(doc, row.title) }
    setSaved('unsaved')
    const t = setTimeout(flushNow, 900)
    return () => clearTimeout(t)
  }, [doc, row?.id]) // eslint-disable-line react-hooks/exhaustive-deps
  // back on this tab: if the Budget changed the agreement meanwhile (and nothing here is unsaved), show the new version
  useEffect(() => {
    const refresh = async () => {
      if (document.visibilityState !== 'visible' || pending.current || !rowRef.current || rowRef.current.status !== 'draft') return
      const { data } = await supabase.from('agreements').select('doc, updated_at').eq('id', rowRef.current.id).single()
      const srv = data as { doc: DocState; updated_at: string } | null
      if (!srv || pending.current || srv.updated_at === seen.current) return
      seen.current = srv.updated_at; skipSave.current = true; setDoc(srv.doc)
    }
    document.addEventListener('visibilitychange', refresh); window.addEventListener('focus', refresh)
    return () => { document.removeEventListener('visibilitychange', refresh); window.removeEventListener('focus', refresh) }
  }, [])
  useEffect(() => {
    const onHide = () => { if (document.visibilityState === 'hidden') flushOnExit() }
    const onUnload = (e: BeforeUnloadEvent) => {
      // Saved on the way out when possible; otherwise ask the browser to warn before leaving.
      if (pending.current && !flushOnExit()) { e.preventDefault(); e.returnValue = '' }
    }
    document.addEventListener('visibilitychange', onHide)
    window.addEventListener('beforeunload', onUnload)
    return () => {
      document.removeEventListener('visibilitychange', onHide)
      window.removeEventListener('beforeunload', onUnload)
      flushNow() // leaving the editor inside the portal (sidebar link, back button)
    }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps

  // Printing (button or Ctrl+P): lay the document out into our own pages first (see printPages.ts).
  const fileName = useRef('')
  fileName.current = doc ? agreementFileName(doc.v, row?.title ?? '', row?.status === 'signed') : ''
  useEffect(() => {
    const t = printFileName(fileName)
    const before = () => { t.before(); buildPrintPages(sourceDoc()) }
    const after = () => { t.after(); removePrintPages() }
    window.addEventListener('beforeprint', before)
    window.addEventListener('afterprint', after)
    return () => { window.removeEventListener('beforeprint', before); window.removeEventListener('afterprint', after); removePrintPages() }
  }, [])

  const [firmLogo, setFirmLogo] = useState('')
  useEffect(() => { loadFirmLogo().then(setFirmLogo).catch(() => {}) }, [])

  // Table of contents page numbers for the on-screen document (print and Pages view number their own copies).
  const [tocPages, setTocPages] = useState<Record<number, number>>({})
  useEffect(() => {
    if (!doc) return
    const t = setTimeout(() => { document.fonts.ready.then(() => { const src = sourceDoc(); if (src) setTocPages((old) => { const n = sectionStartPages(src); return JSON.stringify(n) === JSON.stringify(old) ? old : n }) }) }, 400)
    return () => clearTimeout(t)
  }, [doc, ui.mode])

  // "Pages" view: rebuild the print layout shortly after the document changes.
  const pagesRef = useRef<HTMLDivElement>(null)
  const [pageCount, setPageCount] = useState(0)
  useEffect(() => {
    if (!ui.pages) return
    const t = setTimeout(() => { document.fonts.ready.then(() => { const src = sourceDoc(), host = pagesRef.current; if (src && host) setPageCount(buildPages(src, host)) }) }, 200)
    return () => clearTimeout(t)
  }, [ui.pages, doc, ui.mode])

  if (err && !doc) return <p className="err">{err}</p>
  if (!doc || !model || !row) return <p>Loading…</p>

  const locked = row.status !== 'draft'
  const up = (f: (d: DocState) => void) => { if (locked) { setErr(row.status === 'sent' ? 'Published to the client, so it’s locked. Unpublish it to edit.' : 'This agreement is signed and can’t be changed.'); return }
    setDoc((d) => { const c: DocState = JSON.parse(JSON.stringify(d)); f(c); c.br = 2; return c }) }
  const setV = (k: string) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>) => { const val = e.target.value; up((d) => { d.v[k] = val }) }
  const draft = ui.mode === 'draft'
  const marks = doc.marks ?? 'none'
  const showMarks = marks === 'text'
  const openClause = (sec: number, cl: string) => patchUi({ openSec: sec, openCl: cl, check: false })

  const publish = async () => {
    setErr('')
    if (!row.client_id) return setErr('Link this agreement to a project (and its client) first.')
    if (!doc.v.archSig && !window.confirm('Your signature isn’t on the Architect line yet. Publish anyway?')) return
    if (model.issues.length && !window.confirm(`There are ${model.issues.length} open issues (empty fill points or payment totals). Publish anyway?`)) return
    setAskPublish(true) // choose: tell the client now, or publish quietly and send it yourself
  }
  const doPublish = async (notify: boolean) => {
    setAskPublish(false)
    await flushNow()
    const { error } = await supabase.rpc('publish_agreement', { p_id: row.id, p_sections: model.secs.map((x) => x.n), p_logo: doc.v.logo ? '' : firmLogo, p_notify: notify })
    if (error) setErr(error.message); else setRow({ ...row, status: 'sent', sent_at: new Date().toISOString() })
  }
  const unpublish = async () => {
    if (!window.confirm('Take this agreement back from the client portal so you can edit it? The client can no longer sign this version.')) return
    const { error } = await supabase.rpc('unpublish_agreement', { p_id: row.id })
    if (error) setErr(error.message); else { setErr(''); setRow({ ...row, status: 'draft', sent_at: null }) }
  }
  const signView: SignView | undefined = sig ? { initials: sig.initials, initImg: sig.initials_img, sigImg: sig.signature, name: sig.signer_name, title: sig.signer_title, date: sig.signed_at,
    cert: { email: sig.signer_email, signedAt: sig.signed_at, ip: sig.ip, ua: sig.user_agent, hash: sig.doc_hash, method: sig.method, publishedAt: row.sent_at ?? null } } : undefined
  // Field positions come from the Final view, which is what Download PDF prints.
  const measureFinal = async () => {
    const prev = ui.mode
    if (prev !== 'final') { patchUi({ mode: 'final' }); await new Promise((r) => setTimeout(r, 250)) }
    const src = sourceDoc()
    const layout = src ? measureLayout(src) : null
    if (prev !== 'final') patchUi({ mode: prev })
    return layout
  }
  const printPdf = () => {
    const prev = ui.mode
    patchUi({ mode: 'final' })
    const restore = () => { patchUi({ mode: prev }); window.removeEventListener('afterprint', restore) }
    window.addEventListener('afterprint', restore)
    setTimeout(() => window.print(), 150)
  }

  return (
    <div className="stack" style={{ gap: 0 }}>
      <div className="ag-toolbar no-print">
        <div>
          <Link to="/proposals" style={{ fontSize: 14, fontWeight: 700, textDecoration: 'none' }}>‹ Proposals/Agreements</Link>
          <h1 style={{ fontSize: 21, marginTop: 4 }}>{row.title}</h1>
        </div>
      </div>
      <div className="ag-wrap">
        <HeldCtx.Provider value={held}><ProjCtx.Provider value={row.project_id}><Outline doc={doc} model={model} ui={ui} patchUi={patchUi} up={up} setV={setV} firmLogo={firmLogo} setFirmLogo={setFirmLogo} /></ProjCtx.Provider></HeldCtx.Provider>
        <main className="ag-main">
          <div className={ui.pages ? 'ag-src-offscreen' : undefined} aria-hidden={ui.pages || undefined}>
            <Document tocPages={tocPages} logo={doc.v.logo || firmLogo} doc={doc} model={model} draft={draft} showMarks={showMarks} changesIn={marks} onOpen={openClause}
              breaks={doc.pb ?? []} onToggleBreak={(id) => up((d) => { const b = new Set(d.pb ?? []); if (b.has(id)) b.delete(id); else b.add(id); d.pb = [...b] })} sign={signView} />
          </div>
          {ui.pages && <div ref={pagesRef} className="ag-screen-pages" aria-label="Agreement, print layout" />}
        </main>
        <aside className="ag-tools no-print" aria-label="Document tools">
          <div className="ag-tool" style={{ flexDirection: 'row', alignItems: 'center', flexWrap: 'wrap', gap: 8 }}>
            <span className="status" style={{ background: row.status === 'draft' ? '#fff' : row.status === 'sent' ? '#eef2f6' : '#e7f6ec' }}>{row.status[0].toUpperCase() + row.status.slice(1)}</span>{' '}
            <span className="muted" aria-live="polite" style={{ fontSize: 13 }}>{saved === 'saved' ? 'All changes saved' : saved === 'saving' ? 'Saving…' : 'Unsaved changes'}</span>
          </div>
          <ProjectLink agreementId={row.id} projectId={row.project_id} clientId={row.client_id} cover={doc.v}
            onLinked={(project_id, client_id) => setRow((r) => (r ? { ...r, project_id, client_id } : r))}
            fillCover={(vals) => up((d) => { Object.assign(d.v, vals) })} />
          <AgreementNotes agreementId={row.id} feeNote={lumpedNote(doc)} />
          <div className="ag-tool">
            <span className="l">View</span>
            <div className="ag-seg" role="group" aria-label="View">
              <button type="button" aria-pressed={draft} onClick={() => patchUi({ mode: 'draft' })}>Draft</button>
              <button type="button" aria-pressed={!draft} onClick={() => patchUi({ mode: 'final' })}>Final</button>
            </div>
            <span className="l" style={{ margin: '6px 0 0' }}>Revision marks</span>
            <div className="ag-seg" role="group" aria-label="Revision marks">
              <button type="button" aria-pressed={marks === 'none'} onClick={() => up((d) => { delete d.marks })} title="Edited wording reads as normal text; no strike-outs and no Modifications Report">None</button>
              <button type="button" aria-pressed={marks === 'text'} onClick={() => up((d) => { d.marks = 'text' })} title="Additions underlined, deletions struck through, plus a Modifications Report">In the text</button>
              <button type="button" aria-pressed={marks === 'report'} onClick={() => up((d) => { d.marks = 'report' })} title="Clean text with a Modifications Report at the end">Report</button></div>
            <span className="muted" style={{ fontSize: 12 }}>Applies to the PDF and the client portal.</span>
            <span className="l" style={{ margin: '6px 0 0' }}>Layout</span>
            <div className="ag-seg" role="group" aria-label="Layout">
              <button type="button" aria-pressed={!ui.pages} onClick={() => patchUi({ pages: false })}>Continuous</button>
              <button type="button" aria-pressed={ui.pages} onClick={() => patchUi({ pages: true })} title="Show the document as it will print, page by page">Pages</button>
            </div>
            {ui.pages && <p className="muted" style={{ margin: 0, fontSize: 12 }}><em>{pageCount || '…'} page{pageCount === 1 ? '' : 's'}, US Letter. Page breaks are added in Continuous: hover a heading.</em></p>}
          </div>
          <div className="ag-tool">
            <button type="button" className="btn secondary" aria-expanded={ui.check} onClick={() => patchUi({ check: !ui.check })}>{model.issues.length ? `Check document (${model.issues.length})` : 'Check document ✓'}</button>
            {ui.check && (
              <div role="region" aria-label="Document check" style={{ fontSize: 13 }}>
                {model.issues.length ? <>
                  <p style={{ margin: '0 0 6px', fontWeight: 700, color: '#8a4b00' }}>Fix these before sending</p>
                  <ul style={{ margin: 0, padding: 0, listStyle: 'none', display: 'flex', flexDirection: 'column', gap: 6 }}>
                    {model.issues.map((i, k) => <li key={k}><button type="button" className="linkbtn" style={{ textDecoration: 'underline', textAlign: 'left' }} onClick={() => openClause(i.sec, i.cl)}>{i.t}</button></li>)}</ul>
                </> : <p style={{ margin: 0, fontWeight: 700, color: 'var(--green)' }}>All fill points are complete and the payments add up to 100%.</p>}
                <p className="muted" style={{ margin: '6px 0 0' }}>{model.changes.length} change(s) to the standard text{marks === 'none' ? ' (revision marks are off, so they read as normal text).' : ' will be listed in the Modifications Report.'}</p>
              </div>)}
          </div>
          <div className="ag-tool">
            <span className="l">Export</span>
            <button type="button" className="btn secondary" onClick={printPdf}>Download PDF</button>
            <button type="button" className="btn secondary" onClick={() => patchUi({ fillable: !ui.fillable })} aria-expanded={ui.fillable}>Make fillable…</button>
            {ui.fillable && <FillablePanel onClose={() => patchUi({ fillable: false })} measure={measureFinal} />}
          </div>
          <div className="ag-tool">
            {row.status === 'draft' && <><button type="button" className="btn" onClick={publish}>Publish to client portal</button>
              <p className="muted" style={{ margin: 0, fontSize: 12 }}>The client initials each section and signs in their portal. Your signature should already be on the Architect line.</p></>}
            {row.status === 'sent' && <><p style={{ margin: 0, fontSize: 13 }}><strong>Waiting for the client’s signature.</strong> Published {row.sent_at ? new Date(row.sent_at).toLocaleDateString('en-US', { month: 'short', day: 'numeric' }) : ''}; the text is locked.</p>
              <button type="button" className="btn small secondary" onClick={unpublish}>Unpublish to edit</button></>}
            {(row.status === 'draft' || row.status === 'sent') && row.project_id && <p className="muted" style={{ margin: 0, fontSize: 12 }}>Signed on paper? Record the signed copy on the project’s <Link to={`/projects/${row.project_id}`} state={{ tab: 'contract' }}>Contract</Link> tab.</p>}
            {row.status === 'signed' && !sig && row.signed_copy && <>
              <p style={{ margin: 0, fontSize: 13, color: 'var(--green)' }}><strong>Signed on paper by {row.paper_signer}</strong>{row.signed_at ? ` on ${new Date(row.signed_at).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })}` : ''}. Fees and payment schedule are locked to the project; the client sees the signed copy in their portal.</p>
              <SignedCopyLink path={row.signed_copy} className="btn small secondary" /></>}
            {row.status === 'signed' && sig && <p style={{ margin: 0, fontSize: 13, color: 'var(--green)' }}><strong>Signed by {sig.signer_name}</strong> on {new Date(sig.signed_at).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })}. Download PDF includes the signing certificate.</p>}
          </div>
          {err && <p className="err" role="alert" style={{ margin: 0, fontSize: 13 }}>{err}</p>}
          {askPublish && <div className="cs-modal" role="dialog" aria-modal="true" aria-labelledby="pub-h" onMouseDown={(e) => { if (e.target === e.currentTarget) setAskPublish(false) }}>
            <div className="cs-modal-box card pad stack">
              <h2 id="pub-h" style={{ margin: 0 }}>Publish to the client portal</h2>
              <p style={{ margin: 0 }}>The agreement appears in the client’s portal, ready to initial and sign, and its text is locked until you unpublish it. Should the client be told now?</p>
              <div className="stack" style={{ gap: 8 }}>
                <button type="button" className="btn" onClick={() => doPublish(true)}>Publish and notify the client</button>
                <p className="muted" style={{ margin: '-4px 0 4px', fontSize: 12 }}>Emails the client’s contacts “Your agreement is ready to sign” and posts it in their updates.</p>
                <button type="button" className="btn secondary" onClick={() => doPublish(false)}>Publish without notifying</button>
                <p className="muted" style={{ margin: '-4px 0 4px', fontSize: 12 }}>No email or update. The agreement is waiting in their portal when you tell them yourself.</p>
              </div>
              <button type="button" className="linkbtn" style={{ alignSelf: 'flex-start' }} onClick={() => setAskPublish(false)}>Cancel</button>
            </div>
          </div>}
        </aside>
      </div>
    </div>
  )
}

// ---------------------------------------------------------------- outline (sidebar)
type OutlineProps = { doc: DocState; model: ReturnType<typeof build>; ui: UI; patchUi: (p: Partial<UI>) => void; up: (f: (d: DocState) => void) => void
  setV: (k: string) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>) => void
  firmLogo?: string; setFirmLogo?: (u: string) => void }

function Field({ id, label, children, hint }: { id: string; label: string; children: ReactNode; hint?: string }) {
  return <div><label className="l" htmlFor={id}>{label}</label>{children}{hint && <p className="muted" style={{ margin: '4px 0 0', fontSize: 12 }}><em>{hint}</em></p>}</div>
}

function Outline({ doc, model, ui, patchUi, up, setV, firmLogo, setFirmLogo }: OutlineProps) {
  const agTypes = useAgreementTypes()
  const v = doc.v
  const inp = (k: string, label: string, type = 'text') => <Field id={'ag-' + k} label={label}><input id={'ag-' + k} type={type} className="input" value={v[k] ?? ''} onChange={setV(k)} /></Field>
  const ta = (k: string, label: string, rows = 3, hint?: string) => <Field id={'ag-' + k} label={label} hint={hint}><textarea id={'ag-' + k} className="input" rows={rows} value={v[k] ?? ''} onChange={setV(k)} /></Field>
  const chipsOf = (c: CView) => [c.off ? ['Omitted', RED, '#fdecea'] : null, c.modified ? ['Modified', BLUE, '#e8f1fb'] : null, c.added ? ['Added', BLUE, '#e8f1fb'] : null, c.missing.length ? ['Needs info', '#8a4b00', '#fdf1dc'] : null, c.locked ? ['🔒', '#777', 'transparent'] : null, c.unlocked ? ['🔓 Unlocked', '#8a4b00', '#fdf1dc'] : null].filter(Boolean) as string[][]
  const label = (c: CView) => `${c.num} ${c.title.replace(/\{[^}]+\}/g, (x) => model.FP[x.slice(1, -1)]?.[1] || '…')}`

  return (
    <aside className="ag-out no-print" aria-label="Agreement outline">
      <OutlineResizer />
      <div style={{ padding: '14px 16px', borderBottom: '1px solid var(--line)', background: '#f6f5f2' }}>
        <p className="muted" style={{ margin: 0, fontSize: 13 }}>Standard form · <strong style={{ color: 'var(--text)' }}>Owner–Architect Agreement</strong></p>
        <p style={{ margin: '6px 0 0', fontSize: 13, lineHeight: 1.4 }}>Grey text in the agreement is a <strong>fill point</strong>; orange still needs filling in. Click any clause to open it here. Standard text is locked until you choose <em>Edit wording</em>, and every change is tracked.</p>
      </div>
      <div style={{ padding: '10px 16px', borderBottom: '1px solid #ece9e3', display: 'flex', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}>
        <span style={{ fontSize: 13, fontWeight: 700 }}>Terms</span>
        <div className="ag-seg" role="group" aria-label="Terms">
          <button type="button" aria-pressed={doc.terms !== 'custom'} onClick={() => up((d) => { delete d.terms })}>Standard</button>
          <button type="button" aria-pressed={doc.terms === 'custom'} onClick={() => { if (confirm('Switch this agreement to custom terms? Every clause becomes editable for this agreement only (use for consulting or other non-standard contracts).')) up((d) => { d.terms = 'custom' }) }}>Custom</button>
        </div>
        <span className="muted" style={{ fontSize: 12, flexBasis: '100%' }}>{doc.terms === 'custom' ? 'Every clause can be edited for this agreement.' : 'General clauses (🔒) use the firm standard; project, scope, consultants, phases, exclusions and fees stay editable.'}</span>
      </div>
      <div style={{ borderBottom: '1px solid #ece9e3' }}>
        <button type="button" className="ag-row" style={{ padding: '13px 16px', fontWeight: 700 }} aria-expanded={ui.openSec === 0} onClick={() => { patchUi({ openSec: ui.openSec === 0 ? -1 : 0 }); scrollDoc(0) }}>{ui.openSec === 0 ? '▾' : '▸'} Cover · Parties &amp; Project</button>
        {ui.openSec === 0 && <div className="ag-f" style={{ padding: '4px 16px 16px', background: '#fbfaf8' }}>
          <LogoField value={v.logo ?? ''} firmLogo={firmLogo ?? ''} onFirmLogo={setFirmLogo ?? (() => {})} onChange={(u) => up((d) => { if (u) d.v.logo = u; else delete d.v.logo })} />
          {inp('date', 'Agreement date', 'date')}
          <Field id="ag-version" label="Version" hint="Used in the PDF file name: Project – Date – Agreement – V1."><input id="ag-version" className="input" style={{ maxWidth: 120 }} value={v.version ?? ''} placeholder="1" onChange={setV('version')} /></Field>
          {inp('ownerName', 'Owner name')}
          {ta('ownerAddr', 'Owner business address')}
          {inp('ownerPhone', 'Owner telephone', 'tel')}
          {ta('ownerEmail', 'Owner email(s)', 2, 'One per line.')}
          {ta('archContacts', 'Architect contacts', 4)}
          {inp('projName', 'Project name')}
          {inp('projAddr', 'Project address')}
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
            {inp('projSize', 'Size')}
            <Field id="ag-pt" label="Type"><TypePicker id="ag-pt" options={agTypes} value={v.projType ?? ''} onChange={(t) => up((d) => { d.v.projType = t; d.v.projTypeText = agTypes.filter(([c]) => t.split(',').includes(c)).map(([, n]) => n).join(', ') })} /></Field>
          </div>
          {inp('signer', 'Architect signature line')}
          <SignatureField value={v.archSig ?? ''} onChange={(u) => up((d) => { if (u) d.v.archSig = u; else delete d.v.archSig })} />
        </div>}
      </div>
      <AbbrPanel doc={doc} model={model} up={up} />
      {model.secs.map((s) => {
        const open = ui.openSec === s.n
        const nOff = s.clauses.filter((c) => c.off).length, nMod = s.clauses.filter((c) => c.modified || c.added).length, nMiss = s.clauses.filter((c) => c.missing.length).length
        const nextNum = `${s.n}.${s.clauses.filter((c) => !c.sub).length + 1}`
        return (
          <div key={s.n} style={{ borderBottom: '1px solid #ece9e3' }}>
            <button type="button" className="ag-row" style={{ padding: '12px 16px' }} aria-expanded={open} onClick={() => { patchUi({ openSec: open ? -1 : s.n }); if (!open) scrollDoc(s.n) }}>
              <span style={{ fontWeight: 700 }}>{open ? '▾' : '▸'} {s.n}. {s.title.charAt(0) + s.title.slice(1).toLowerCase()}</span>
              <span className="muted" style={{ display: 'block', fontSize: 12, marginTop: 2, paddingLeft: 16 }}>{[nMiss ? `${nMiss} need info` : '', nMod ? `${nMod} changed` : '', nOff ? `${nOff} omitted` : ''].filter(Boolean).join(' · ')}</span>
            </button>
            {open && <>
              <ul style={{ listStyle: 'none', margin: 0, padding: '0 0 10px' }}>
                {s.clauses.map((c) => (
                  <li key={c.id}>
                    <button type="button" className="ag-row" style={{ padding: '8px 16px 8px 36px', fontSize: 14, background: ui.openCl === c.id ? '#eef2f6' : undefined }} aria-expanded={ui.openCl === c.id}
                      onClick={() => { patchUi({ openCl: ui.openCl === c.id ? '' : c.id, editing: '' }); if (ui.openCl !== c.id) scrollDoc(s.n, c.id) }}>
                      <span style={{ display: 'block' }}>{label(c)}</span>
                      <span style={{ display: 'flex', gap: 4, flexWrap: 'wrap', marginTop: 3 }}>{chipsOf(c).map(([t, fg, bg]) => <span key={t} className="ag-chip" style={{ color: fg, background: bg }}>{t}</span>)}</span>
                    </button>
                    {ui.openCl === c.id && <ClausePanel c={c} doc={doc} model={model} ui={ui} patchUi={patchUi} up={up} setV={setV} />}
                  </li>))}
              </ul>
              <div style={{ padding: '0 16px 14px 36px' }}>
                {ui.addFor !== String(s.n)
                  ? <button type="button" className="btn small secondary" onClick={() => patchUi({ addFor: String(s.n), nTitle: '', nBody: '' })}>+ Add subsection {nextNum}</button>
                  : <div className="ag-panel" style={{ margin: 0 }}>
                      <Field id="ag-nt" label={`Title of ${nextNum}`}><input id="ag-nt" className="input" value={ui.nTitle} onChange={(e) => patchUi({ nTitle: e.target.value })} /></Field>
                      <Field id="ag-nb" label="Text" hint="Each line becomes a paragraph. It shows as an addition to the standard form."><textarea id="ag-nb" className="input" rows={5} value={ui.nBody} onChange={(e) => patchUi({ nBody: e.target.value })} /></Field>
                      <div className="row"><button type="button" className="btn small" onClick={() => { if (!ui.nTitle.trim()) return; const idx = doc.custom.length; up((d) => { d.custom.push({ sec: ui.addFor, title: ui.nTitle.trim(), body: ui.nBody }) }); patchUi({ addFor: '', openCl: 'x' + idx }) }}>Add</button>
                        <button type="button" className="btn small secondary" onClick={() => patchUi({ addFor: '' })}>Cancel</button></div>
                    </div>}
              </div>
            </>}
          </div>)
      })}
      <div className="ag-f" style={{ padding: '14px 16px 24px' }}>
        <Field id="ag-nsec" label="Add a new section at the end"><input id="ag-nsec" className="input" placeholder="e.g. Exhibits" value={ui.newSecTitle} onChange={(e) => patchUi({ newSecTitle: e.target.value })} /></Field>
        <div><button type="button" className="btn small secondary" onClick={() => {
          if (!ui.newSecTitle.trim()) return
          const n = model.secs.length + 1, idx = doc.custom.length
          up((d) => { d.custom.push({ sec: String(n), secTitle: ui.newSecTitle.trim(), title: ui.newSecTitle.trim(), body: '' }) })
          patchUi({ newSecTitle: '', openSec: n, openCl: 'x' + idx })
        }}>+ Add section</button></div>
      </div>
    </aside>
  )
}

function ClausePanel({ c, doc, model, ui, patchUi, up, setV }: OutlineProps & { c: CView }) {
  const isAdmin = useAuth().profile?.role === 'admin'
  const v = doc.v
  const tokens = Array.from(new Set((c.title + ' ' + c.cur).match(/\{[^}]+\}/g) || [])).map((x) => x.slice(1, -1)).filter((l) => model.FP[l])
  const setOff = (off: boolean) => up((d) => { if (off) d.off[c.id] = true; else delete d.off[c.id] })
  const saveEdit = () => up((d) => {
    const title = ui.draftTitle.trim()
    if (c.added && c.customIdx !== undefined) { d.custom[c.customIdx].body = ui.draft; if (title) d.custom[c.customIdx].title = title; return }
    if (ui.draft === c.std) delete d.edits[c.id]; else d.edits[c.id] = ui.draft
    if (!title || title === c.stdTitle) { if (d.titles) delete d.titles[c.id] } else d.titles = { ...(d.titles ?? {}), [c.id]: title }
  })
  const unlock = () => {
    if (!isAdmin) return
    if (!confirm(`Unlock ${c.num} ${c.title.replace(/\.$/, '')} for this agreement? You can then edit or omit it here; every change is tracked and other agreements keep the firm’s standard wording.`)) return
    up((d) => { d.unlocked = [...new Set([...(d.unlocked ?? []), c.id])] })
  }
  const relock = () => {
    if ((c.modified || c.off) && !confirm(`Lock ${c.num} again? Your changes to it are discarded and it goes back to the firm’s standard wording.`)) return
    up((d) => { d.unlocked = (d.unlocked ?? []).filter((x) => x !== c.id); if (!d.unlocked.length) delete d.unlocked; delete d.edits[c.id]; delete d.off[c.id] })
    patchUi({ editing: '' })
  }
  if (c.locked) return (
    <div className="ag-panel">
      <p style={{ margin: 0, fontSize: 13, lineHeight: 1.45 }}>🔒 <strong>Standard terms.</strong> This clause uses the firm’s standard wording on every agreement.</p>
      {tokens.map((l) => { const key = model.FP[l][0]; return key ? <Field key={l} id={`fp-${c.id}-${key}`} label={l}><input id={`fp-${c.id}-${key}`} className="input" style={{ background: '#f1f1f1' }} value={v[key] ?? ''} onChange={setV(key)} /></Field> : null })}
      {isAdmin
        ? <div className="row"><button type="button" className="btn small" onClick={unlock}>🔓 Unlock to edit</button><span className="muted" style={{ fontSize: 12 }}>This agreement only</span></div>
        : <p className="muted" style={{ margin: 0, fontSize: 12 }}>An admin can unlock this clause for this agreement.</p>}
      <p className="muted" style={{ margin: 0, fontSize: 12 }}>To open every clause (e.g. a consulting contract), switch <em>Terms</em> to Custom at the top of this outline.</p>
    </div>
  )
  return (
    <div className="ag-panel">
      {c.unlocked && <p style={{ margin: 0, fontSize: 13, lineHeight: 1.45 }}>🔓 <strong>Unlocked for this agreement.</strong> Standard wording elsewhere. <button type="button" className="linkbtn" onClick={relock}>Lock again</button></p>}
      <div className="ag-seg" role="group" aria-label="Use this clause" style={{ alignSelf: 'flex-start' }}>
        <button type="button" aria-pressed={!c.off} onClick={() => setOff(false)}>Use</button>
        <button type="button" aria-pressed={c.off} onClick={() => setOff(true)} style={c.off ? { background: RED, color: '#fff' } : { color: RED }}>Omit</button>
      </div>
      {(() => {
        const fields = <>
          {tokens.map((l) => {
            const key = model.FP[l][0]
            return key
              ? <Field key={l} id={`fp-${c.id}-${key}`} label={l} hint={key === 'validity' ? 'A number prints as “sixty (60)”; anything else prints as typed.' : undefined}><input id={`fp-${c.id}-${key}`} className="input" style={{ background: '#f1f1f1' }} value={v[key] ?? ''} onChange={setV(key)} /></Field>
              : <p key={l} style={{ margin: 0, fontSize: 13 }}><strong>{l}:</strong> {model.FP[l][1] || '—'} <em className="muted">— set automatically</em></p>
          })}
          <KindEditor c={c} doc={doc} ui={ui} patchUi={patchUi} up={up} setV={setV} />
        </>
        const editable = tokens.some((l) => model.FP[l][0]) || ['program', 'excluded', 'fees', 'dispute', 'rates'].includes(c.kind)
        return c.kind === 'phases' || !editable ? fields : <EditBox key={c.id} label="Details for this clause">{fields}</EditBox>
      })()}
      {(ui.editing !== c.id ? (
        <div className="row">
          <button type="button" className="btn small secondary" onClick={() => patchUi({ editing: c.id, draft: c.cur, draftTitle: c.title })}>Edit wording</button>
          {c.modified && <button type="button" className="btn small secondary" onClick={() => up((d) => { delete d.edits[c.id]; if (d.titles) delete d.titles[c.id] })}>Revert to standard</button>}
          {c.added && <RowMenu label="Clause actions" items={[{ label: 'Delete clause', danger: true, onSelect: () => { up((d) => { d.custom.splice(c.customIdx!, 1) }); patchUi({ openCl: '' }) } }]} />}
        </div>
      ) : (<>
        <Field id={'edt-' + c.id} label="Heading" hint="The clause's title line, after its number."><input id={'edt-' + c.id} className="input" value={ui.draftTitle} onChange={(e) => patchUi({ draftTitle: e.target.value })} /></Field>
        <Field id={'ed-' + c.id} label="Wording" hint={'Words in curly braces are fill points — keep them as they are. Changes read as normal text unless Revision marks are turned on.' + (c.kind !== 'text' && c.kind !== 'program' ? ' This text prints under the heading, above the table.' : '')}>
          <textarea id={'ed-' + c.id} className="input" rows={9} value={ui.draft} onChange={(e) => patchUi({ draft: e.target.value })} /></Field>
        <div className="row"><button type="button" className="btn small" onClick={() => { saveEdit(); patchUi({ editing: '' }) }}>Save wording</button>
          <button type="button" className="btn small secondary" onClick={() => patchUi({ editing: '' })}>Cancel</button></div>
      </>))}
    </div>
  )
}

/** Drag the outline's right edge to resize it; the width is remembered on this computer. */
const OUT_W = 'ag-out-width'
function setOutW(w: number) { document.documentElement.style.setProperty('--ag-out-w', Math.round(Math.min(760, Math.max(320, w))) + 'px') }
function OutlineResizer() {
  const [active, setActive] = useState(false)
  useEffect(() => { try { const w = Number(localStorage.getItem(OUT_W)); if (w) setOutW(w) } catch { /* storage unavailable */ } }, [])
  const start = (e: React.PointerEvent<HTMLDivElement>) => {
    e.preventDefault()
    const left = (e.currentTarget.parentElement as HTMLElement).getBoundingClientRect().left
    setActive(true)
    const moveTo = (ev: PointerEvent) => setOutW(ev.clientX - left)
    const stop = (ev: PointerEvent) => {
      window.removeEventListener('pointermove', moveTo); window.removeEventListener('pointerup', stop)
      setActive(false)
      try { localStorage.setItem(OUT_W, String(Math.round(Math.min(760, Math.max(320, ev.clientX - left))))) } catch { /* storage unavailable */ }
    }
    window.addEventListener('pointermove', moveTo); window.addEventListener('pointerup', stop)
  }
  return <div className={'ag-out-resize' + (active ? ' is-active' : '')} role="separator" aria-orientation="vertical" aria-label="Resize outline" title="Drag to resize" onPointerDown={start} onDoubleClick={() => { setOutW(460); try { localStorage.removeItem(OUT_W) } catch { /* storage unavailable */ } }} />
}

/** 6.2: consultant fees. Linked to the project's Budget when the agreement has a project (client pays = their fee + markup);
 *  shown itemized under the schedule, or lumped into the total (then the breakdown goes in the internal notes). */
function ConsultantFees({ doc, up, fee }: { doc: DocState; up: OutlineProps['up']; fee: number }) {
  const projectId = useContext(ProjCtx)
  const cf = doc.cfee ?? { items: [], show: false }
  const sum = r2(cf.items.reduce((a, x) => a + (+x.amount || 0), 0))
  const ensure = (d: DocState) => { if (!d.cfee) d.cfee = { items: [], show: false }; return d.cfee }
  const add = (label: string) => up((d) => { ensure(d).items.push({ label, amount: '' }) })
  const have = (l: string) => cf.items.some((x) => x.label === l)
  const linked = !!cf.linked
  return (
    <div className="ag-split">
      <strong style={{ fontSize: 14 }}>Consultant fees</strong>
      {linked
        ? <p className="muted" style={{ margin: 0, fontSize: 12.5 }}>Linked to this project’s Budget (their fee + our markup). Change them on the <Link to={`/projects/${projectId}`} state={{ tab: 'budget' }}>project’s Budget</Link>; the total here follows.</p>
        : <p className="muted" style={{ margin: 0, fontSize: 12.5 }}>{projectId ? 'Add consultants on the project’s Budget to link them here.' : 'Link a project to pull these from its Budget, or enter them here.'} They’re part of the total fee.</p>}
      <div className="ag-seg" role="group" aria-label="Consultant fees in the agreement" style={{ alignSelf: 'flex-start' }}>
        <button type="button" aria-pressed={!cf.show} onClick={() => up((d) => { ensure(d).show = false })}>Lump into total</button>
        <button type="button" aria-pressed={cf.show} onClick={() => up((d) => { ensure(d).show = true })}>Show separately</button>
      </div>
      {linked ? <>
        {cf.items.map((x) => (
          <div key={x.id ?? x.label} style={{ display: 'grid', gridTemplateColumns: 'minmax(0,1fr) auto', gap: 8, fontSize: 13.5 }}>
            <span>{x.label}<br /><span className="muted" style={{ fontSize: 12 }}>{money(+(x.theirs ?? 0))} + {x.markup ?? 0}%</span></span>
            <strong className="num">{money(+x.amount)}</strong>
          </div>))}
        <Field id="ag-arch" label="Architecture fee ($)" hint="Total = architecture + consultants."><input id="ag-arch" type="number" min={0} step={50} className="input" value={cf.arch ?? ''}
          onChange={(e) => { const val = e.target.value; up((d) => { const c = ensure(d); c.arch = val; d.v.fee = String(r2((+val || 0) + c.items.reduce((a, x) => a + (+x.amount || 0), 0))) }) }} /></Field>
      </> : <>
        {cf.items.map((x, i) => (
          <div key={i} style={{ display: 'grid', gridTemplateColumns: 'minmax(0,1fr) 110px 24px', gap: 8, alignItems: 'center' }}>
            <input className="input" aria-label={`Consultant ${i + 1}`} value={x.label} onChange={(e) => { const val = e.target.value; up((d) => { ensure(d).items[i].label = val }) }} />
            <input className="input num" aria-label={`${x.label} fee`} type="number" min={0} step={50} placeholder="$" value={x.amount} onChange={(e) => { const val = e.target.value; up((d) => { ensure(d).items[i].amount = val }) }} />
            <button type="button" className="ag-x" aria-label={`Remove ${x.label}`} onClick={() => up((d) => { ensure(d).items.splice(i, 1) })}>×</button>
          </div>))}
        {!projectId && <div className="row" style={{ gap: 6 }}>
          {!have('MEP Engineering') && <button type="button" className="btn small secondary" onClick={() => add('MEP Engineering')}>+ MEP</button>}
          {!have('Structural Engineering') && <button type="button" className="btn small secondary" onClick={() => add('Structural Engineering')}>+ Structural</button>}
          <button type="button" className="btn small secondary" onClick={() => add('Consultant')}>+ Other</button>
        </div>}
      </>}
      {cf.items.length > 0 && <div className="ag-split-total" style={{ gridTemplateColumns: 'minmax(0,1fr) auto' }}>
        <span>Architecture {money(fee - sum)} + consultants {money(sum)}</span><span className="num" style={{ color: sum > fee ? RED : undefined }}>{money(fee)}</span></div>}
      {sum > fee && <p className="err" style={{ margin: 0, fontSize: 12.5 }}>The consultant fees are more than the total fee.</p>}
    </div>)
}

/** internal-notes breakdown when consultant fees are lumped into the total */
function lumpedNote(doc: DocState | null) {
  const cf = doc?.cfee
  if (!doc || !cf || cf.show || !cf.items.some((x) => +x.amount > 0)) return ''
  const fee = +doc.v.fee || 0, sum = cf.items.reduce((a, x) => a + (+x.amount || 0), 0)
  return ['Consultant fees are lumped into the total in this agreement:', `Architecture: ${money(fee - sum)}`,
    ...cf.items.filter((x) => +x.amount > 0).map((x) => `${x.label}: ${money(+x.amount)}${x.theirs ? ` (their fee ${money(+x.theirs)} + ${x.markup ?? 0}% markup)` : ''}`),
    `Total fee: ${money(fee)}`].join('\n')
}

/** columns for the abbreviations key: as chosen, else two once it has more than 8 entries */
const abbrCols = (doc: DocState): 1 | 2 => doc.abbrCols ?? ((doc.abbr ?? []).filter((x) => x.k.trim()).length > 8 ? 2 : 1)
/** Abbreviations key (printed under the table of contents). "Find in this agreement" adds the known abbreviations its text uses. */
function AbbrPanel({ doc, model, up }: { doc: DocState; model: ReturnType<typeof build>; up: OutlineProps['up'] }) {
  const [open, setOpen] = useState(false)
  const list = doc.abbr ?? []
  const ensure = (d: DocState) => { if (!d.abbr) d.abbr = []; return d.abbr }
  const find = () => {
    const text = [
      ...model.secs.flatMap((s) => s.clauses.filter((c) => !c.off).map((c) => c.title + ' ' + c.cur)),
      ...numberedPhases(doc).filter((r) => r.p.on).map((r) => [r.ab, r.name, r.p.scope, r.p.deliv, r.p.note ?? ''].join(' ')),
      ...doc.ex.filter((x) => x.on).map((x) => x.t), Object.values(doc.v).join(' '),
    ].join(' ')
    const have = new Set(list.map((x) => x.k))
    const found = Object.keys(ABBR_DICT).filter((k) => !have.has(k) && !(k === 'RFIs' && have.has('RFI'))
      && new RegExp('(^|[^A-Za-z0-9&/])' + k.replace(/[&/]/g, (m) => '\\' + m) + '(?![A-Za-z0-9])').test(text))
      .filter((k) => !(k === 'RFIs' && found0(text)))
    // custom phase abbreviations
    const xs = (doc.xph ?? []).filter((x) => x.on && x.ab && !have.has(x.ab) && !found.includes(x.ab)).map((x) => ({ k: x.ab, v: (x.name || '') + ' phase' }))
    up((d) => { const a = ensure(d); found.forEach((k) => a.push({ k, v: ABBR_DICT[k] })); xs.forEach((x) => a.push(x)); a.sort((p, q) => p.k.localeCompare(q.k)) })
  }
  const found0 = (t: string) => /(^|[^A-Za-z])RFI(?![A-Za-z])/.test(t)
  return (
    <div style={{ borderBottom: '1px solid #ece9e3' }}>
      <button type="button" className="ag-row" style={{ padding: '12px 16px' }} aria-expanded={open} onClick={() => setOpen(!open)}>
        <strong>Abbreviations</strong> <span className="muted" style={{ fontSize: 12 }}>{list.length ? `${list.length} in the key` : 'none yet'}</span></button>
      {open && <div className="ag-f" style={{ padding: '0 16px 14px' }}>
        <p className="muted" style={{ margin: 0, fontSize: 12 }}>Printed under the table of contents. Leave empty to print no key.</p>
        <div><button type="button" className="btn small" onClick={find}>Find abbreviations in this agreement</button></div>
        <div className="ag-seg" role="group" aria-label="Abbreviation columns" style={{ alignSelf: 'flex-start' }}>
          <button type="button" aria-pressed={abbrCols(doc) === 1} onClick={() => up((d) => { d.abbrCols = 1 })}>One column</button>
          <button type="button" aria-pressed={abbrCols(doc) === 2} onClick={() => up((d) => { d.abbrCols = 2 })}>Two columns</button>
        </div>
        {list.map((x, i) => (
          <div key={i} style={{ display: 'grid', gridTemplateColumns: '90px minmax(0,1fr) 24px', gap: 8, alignItems: 'center' }}>
            <input className="input" aria-label={`Abbreviation ${i + 1}`} value={x.k} onChange={(e) => { const val = e.target.value; up((d) => { ensure(d)[i].k = val }) }} />
            <input className="input" aria-label={`Meaning of ${x.k}`} value={x.v} onChange={(e) => { const val = e.target.value; up((d) => { ensure(d)[i].v = val }) }} />
            <button type="button" className="ag-x" aria-label={`Remove ${x.k}`} onClick={() => up((d) => { ensure(d).splice(i, 1) })}>×</button>
          </div>))}
        <div className="row" style={{ gap: 6 }}>
          <button type="button" className="btn small secondary" onClick={() => up((d) => { ensure(d).push({ k: '', v: '' }) })}>+ Add</button>
          {list.length > 1 && <button type="button" className="btn small secondary" onClick={() => up((d) => { ensure(d).sort((p, q) => p.k.localeCompare(q.k)) })}>Sort A–Z</button>}
        </div>
      </div>}
    </div>)
}

/** An editable area: read-only until Edit; Save closes it (changes save as you type). */
function EditBox({ label, children }: { label: string; children: ReactNode }) {
  const [on, setOn] = useState(false)
  return (
    <div className={'ag-editbox' + (on ? ' is-on' : '')}>
      <div className="ag-editbox-bar">
        <span className="muted" style={{ fontSize: 12 }}>{on ? 'Editing' : label}</span>
        <button type="button" className={'btn small' + (on ? '' : ' secondary')} onClick={() => setOn(!on)}>{on ? 'Save' : 'Edit'}</button>
      </div>
      <fieldset disabled={!on} className="ag-f ag-editbox-body">{children}</fieldset>
    </div>)
}

/** 2.12 services not included: drag ⠿ to reorder, tick to include, edit each item's wording in place. */
function ExcludedEditor({ doc, up, ui, patchUi }: { doc: DocState; up: OutlineProps['up']; ui: UI; patchUi: (p: Partial<UI>) => void }) {
  const [drag, setDrag] = useState<{ from: number; over: number; below: boolean } | null>(null)
  const grab = useRef(-1)
  const move = (from: number, to: number) => up((d) => { const [x] = d.ex.splice(from, 1); d.ex.splice(to > from ? to - 1 : to, 0, x) })
  const add = () => { const t = ui.exNew.trim(); if (!t) return; up((d) => { d.ex.push({ t, on: true }) }); patchUi({ exNew: '' }) }
  return <>
    <p className="muted" style={{ margin: 0, fontSize: 12 }}>Drag <span aria-hidden="true">⠿</span> to reorder. Untick to leave an item out; click its text to edit it.</p>
    <ul className="ag-ph-list" onDragEnd={() => { setDrag(null); grab.current = -1 }}>
      {doc.ex.map((x, i) => {
        const cls = 'ag-ph' + (drag?.from === i ? ' is-drag' : '') + (drag && drag.over === i && drag.from !== i ? (drag.below ? ' drop-below' : ' drop-above') : '') + (x.on ? '' : ' is-off')
        return (
          <li key={i} className={cls} draggable
            onDragStart={(e) => { if (grab.current !== i) { e.preventDefault(); return } e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', String(i)); setDrag({ from: i, over: i, below: false }) }}
            onDragOver={(e) => { if (!drag) return; e.preventDefault(); const b = e.currentTarget.getBoundingClientRect(); const below = e.clientY > b.top + b.height / 2; if (drag.over !== i || drag.below !== below) setDrag({ ...drag, over: i, below }) }}
            onDrop={(e) => { e.preventDefault(); if (drag && drag.from !== i) move(drag.from, drag.below ? i + 1 : i); setDrag(null); grab.current = -1 }}>
            <div className="ag-ph-head" style={{ alignItems: 'flex-start' }}>
              <span className="ag-ph-grab" title="Drag to reorder" aria-hidden="true" style={{ marginTop: 6 }} onMouseDown={() => { grab.current = i }} onMouseUp={() => { grab.current = -1 }}>⠿</span>
              <input type="checkbox" aria-label={`Include “${x.t}”`} checked={x.on} style={{ marginTop: 8 }} onChange={(e) => up((d) => { d.ex[i].on = e.target.checked })} />
              <textarea className="ag-ex-text" aria-label={`Excluded service ${i + 1}`} rows={1} value={x.t}
                ref={(el) => { if (el) { el.style.height = 'auto'; el.style.height = el.scrollHeight + 'px' } }}
                onChange={(e) => { const t = e.target.value.replace(/\n/g, ' '); up((d) => { d.ex[i].t = t }) }} />
              <RowMenu label={`Actions for ${x.t}`} items={[
                { label: 'Move up', onSelect: () => { if (i > 0) move(i, i - 1) } },
                { label: 'Move down', onSelect: () => { if (i < doc.ex.length - 1) move(i, i + 2) } },
                { label: 'Remove', danger: true, onSelect: () => up((d) => { d.ex.splice(i, 1) }) },
              ]} />
            </div>
          </li>)
      })}
    </ul>
    <div className="row" style={{ flexWrap: 'nowrap' }}><label className="sr" htmlFor="ag-exn">New excluded service</label>
      <input id="ag-exn" className="input" placeholder="Add an excluded service" value={ui.exNew} onChange={(e) => patchUi({ exNew: e.target.value })} onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); add() } }} />
      <button type="button" className="btn small secondary" onClick={add}>Add</button></div>
  </>
}

/** Take a phase out of the agreement: switch it off, drop its dollars from the total, and re-spread the fee by phase
 *  over the phases that stay (their dollars don't change). Used by × in 6.2 and by unticking a phase in 2.11. */
function leaveOutKey(d: DocState, k: string) {
  const rows = phaseRows(d).filter((r) => r.p.on)
  const nameOf = (c: string) => rows.find((r) => r.key === c)?.name ?? PHN.find(([x]) => x === c)?.[1] ?? c
  if (k.startsWith('x:')) { const x = d.xph?.find((y) => 'x:' + y.id === k); if (x) x.on = false } else if (d.ph[k]) d.ph[k].on = false
  if (!d.split || !(+(d.split[k] ?? 0) > 0)) return
  const onCodes = rows.map((r) => r.key)
  const T = +d.v.fee || 0
  const amts = Object.fromEntries(onCodes.map((c) => [c, T * (+(d.split?.[c] ?? 0) || 0) / 100]))
  const rest = onCodes.filter((c) => c !== k)
  const nt = Math.round(rest.reduce((a, c) => a + amts[c], 0) * 100) / 100
  d.v.fee = String(nt)
  d.split = Object.fromEntries(rest.map((c) => [c, String(nt ? Math.round(amts[c] / nt * 1e8) / 1e6 : 0)]))
  if (d.cfee?.linked) d.cfee.arch = String(Math.round((nt - d.cfee.items.reduce((a, x) => a + (+x.amount || 0), 0)) * 100) / 100)
  d.pay = d.pay.map((p) => { const ps = (p.phases ?? []).filter((c) => c !== k); return { ...p, phases: ps, phase: ps.length ? ps.map(nameOf).join(', ') : p.phase,
    pct: ps.length ? String(Math.round(ps.reduce((a, c) => a + (+(d.split?.[c] ?? 0) || 0), 0) * 10000) / 10000) : p.pct } })
    .filter((p) => !(p.phases && p.phases.length === 0 && (p.phase === nameOf(k) || !p.phase)))
  if (!d.pay.length) d.pay = rest.map((c, i) => ({ label: `Payment ${i + 1}`, due: `Due at completion of ${nameOf(c)}`, phase: nameOf(c), pct: d.split![c], phases: [c] }))
  d.detached = true
}

/** After the Budget changed this agreement (database link), keep the editor's own edits and take the linked parts from the server. */
function mergeLinked(local: DocState, server: DocState): DocState {
  const out: DocState = JSON.parse(JSON.stringify(local))
  out.split = server.split; out.pay = server.pay; out.v = { ...out.v, fee: server.v.fee }; if (server.cfee) out.cfee = server.cfee
  Object.keys(server.ph ?? {}).forEach((k) => { out.ph[k] = { ...(out.ph[k] ?? server.ph[k]), on: server.ph[k].on } })
  const sx = server.xph ?? [], lx = out.xph ?? []
  out.xph = [...lx.map((x) => { const s2 = sx.find((y) => y.id === x.id); return s2 ? { ...x, on: s2.on, name: s2.name } : x }), ...sx.filter((y) => !lx.some((x) => x.id === y.id))]
  if (server.br) out.br = server.br
  return out
}

/** 2.11 phases: compact rows (grab handle to reorder, tick to include, click to open the details). */
function PhasesEditor({ doc, up }: { doc: DocState; up: OutlineProps['up'] }) {
  const [open, setOpen] = useState('')
  const [drag, setDrag] = useState<{ key: string; over: string; below: boolean } | null>(null)
  const grab = useRef('')
  const rows = numberedPhases(doc)
  const move = (key: string, to: string, below: boolean) => up((d) => {
    const keys = phaseRows(d).map((r) => r.key).filter((k) => k !== key)
    let i = keys.indexOf(to); if (i < 0) return
    if (below) i++
    keys.splice(i, 0, key)
    d.phOrder = keys
  })
  const step = (key: string, dir: -1 | 1) => {
    const keys = rows.map((r) => r.key), i = keys.indexOf(key), j = i + dir
    if (j < 0 || j >= keys.length) return
    move(key, keys[j], dir === 1)
  }
  const addCustom = () => {
    const id = Math.random().toString(36).slice(2, 9)
    up((d) => { d.xph = [...(d.xph ?? []), { id, ab: '', name: '', after: 'SD', on: true, meet: 0, rev: 0, scope: '', deliv: '', note: '' }] })
    setOpen('x:' + id)
  }
  return <>
    <div className="ag-seg" role="group" aria-label="Unticked phases" style={{ alignSelf: 'flex-start' }}>
      <button type="button" aria-pressed={doc.phOff !== 'hide'} onClick={() => up((d) => { delete d.phOff })}>Unticked: “Intentionally omitted”</button>
      <button type="button" aria-pressed={doc.phOff === 'hide'} onClick={() => up((d) => { d.phOff = 'hide' })}>Unticked: leave out</button>
    </div>
    <p className="muted" style={{ margin: 0, fontSize: 12 }}>Drag <span aria-hidden="true">⠿</span> to reorder. Tick a phase to include it; click its name to edit its scope.</p>
    <ul className="ag-ph-list" onDragEnd={() => { setDrag(null); grab.current = '' }}>
      {rows.map((r) => {
        const p = r.p, isOpen = open === r.key
        const set = (k: string, val: string | boolean) => up((d) => {
          const tgt = r.x !== undefined ? d.xph![r.x] : d.ph[r.ab]
          ;(tgt as unknown as Record<string, unknown>)[k] = val
        })
        const std = r.x === undefined ? PHN.find(([k]) => k === r.ab)?.[1] : undefined
        const cls = 'ag-ph' + (drag?.key === r.key ? ' is-drag' : '') + (drag && drag.over === r.key && drag.key !== r.key ? (drag.below ? ' drop-below' : ' drop-above') : '') + (p.on ? '' : ' is-off')
        return (
          <li key={r.key} className={cls} draggable
            onDragStart={(e) => { if (grab.current !== r.key) { e.preventDefault(); return } e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', r.key); setDrag({ key: r.key, over: r.key, below: false }) }}
            onDragOver={(e) => { if (!drag) return; e.preventDefault(); const b = e.currentTarget.getBoundingClientRect(); const below = e.clientY > b.top + b.height / 2; if (drag.over !== r.key || drag.below !== below) setDrag({ ...drag, over: r.key, below }) }}
            onDrop={(e) => { e.preventDefault(); if (drag && drag.key !== r.key) move(drag.key, r.key, drag.below); setDrag(null); grab.current = '' }}>
            <div className="ag-ph-head">
              <span className="ag-ph-grab" title="Drag to reorder" aria-hidden="true" onMouseDown={() => { grab.current = r.key }} onMouseUp={() => { grab.current = '' }}>⠿</span>
              <input type="checkbox" aria-label={`Include ${r.name}`} checked={p.on} onChange={(e) => { if (e.target.checked) set('on', true); else up((d) => { leaveOutKey(d, r.key) }) }} />
              <button type="button" className="ag-ph-name" aria-expanded={isOpen} onClick={() => setOpen(isOpen ? '' : r.key)}>
                <span className="ag-ph-num">{r.label ? r.label.replace('2.11.', '') : '—'}</span>
                <span className="ag-ph-title">{r.name}{r.ab && <span className="muted"> ({r.ab})</span>}{r.x !== undefined && <span className="ag-ph-tag">custom</span>}</span>
                <span aria-hidden="true" className="ag-ph-chev">{isOpen ? '▾' : '▸'}</span>
              </button>
              <RowMenu label={`Actions for ${r.name}`} items={[
                { label: 'Move up', onSelect: () => step(r.key, -1) },
                { label: 'Move down', onSelect: () => step(r.key, 1) },
                ...(r.x !== undefined ? [{ label: 'Delete phase', danger: true, onSelect: () => up((d) => { d.xph!.splice(r.x!, 1); if (d.phOrder) d.phOrder = d.phOrder.filter((k) => k !== r.key) }) }] : []),
              ]} />
            </div>
            {isOpen && <div className="ag-ph-body"><EditBox label="Phase details">
              <div style={{ display: 'grid', gridTemplateColumns: r.x !== undefined ? '2fr 1fr 80px' : 'minmax(0,1fr) 80px', gap: 8 }}>
                <Field id={'phn-' + r.key} label={r.x !== undefined ? 'Phase name' : 'Heading'} hint={std ? `Blank = “${std}”` : undefined}><input id={'phn-' + r.key} className="input" placeholder={std ?? 'e.g. Zoning, Design Review & Site Approvals'} value={p.name ?? ''} onChange={(e) => set('name', e.target.value)} /></Field>
                {r.x !== undefined && <Field id={'pha-' + r.key} label="Abbrev."><input id={'pha-' + r.key} className="input" placeholder="ZDR" value={r.ab} onChange={(e) => set('ab', e.target.value.toUpperCase())} /></Field>}
                <Field id={'phno-' + r.key} label="Number" hint="Blank = auto"><input id={'phno-' + r.key} className="input" placeholder={r.label.replace('2.11.', '')} value={p.num ?? ''} onChange={(e) => set('num', e.target.value)} /></Field>
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                <Field id={'phm-' + r.key} label="Meetings / visits"><input id={'phm-' + r.key} type="number" min={0} className="input" value={p.meet} onChange={(e) => set('meet', e.target.value)} /></Field>
                <Field id={'phr-' + r.key} label="Revision rounds"><input id={'phr-' + r.key} type="number" min={0} className="input" value={p.rev} onChange={(e) => set('rev', e.target.value)} /></Field>
              </div>
              <Field id={'phs-' + r.key} label="Scope (one per line)" hint="[meetings] and [revisions] print as words, e.g. “three (3)”."><textarea id={'phs-' + r.key} className="input" rows={8} value={p.scope} onChange={(e) => set('scope', e.target.value)} /></Field>
              <Field id={'phd-' + r.key} label="Deliverables (one per line)"><textarea id={'phd-' + r.key} className="input" rows={5} value={p.deliv} onChange={(e) => set('deliv', e.target.value)} /></Field>
              <Field id={'pht-' + r.key} label="Notes under the table" hint="Each line becomes a paragraph."><textarea id={'pht-' + r.key} className="input" rows={3} value={p.note ?? ''} onChange={(e) => set('note', e.target.value)} /></Field>
              {r.x !== undefined && <p className="muted" style={{ margin: 0, fontSize: 12 }}>Custom phases are text only: carry this phase’s fee in a standard phase’s share of the fee by phase (6.2).</p>}
            </EditBox></div>}
          </li>)
      })}
    </ul>
    <div><button type="button" className="btn small secondary" onClick={addCustom}>+ Add custom phase</button></div>
  </>
}

function KindEditor({ c, doc, ui, patchUi, up, setV }: Omit<OutlineProps, 'model'> & { c: CView }) {
  const heldCtx = useContext(HeldCtx)
  const v = doc.v
  if (c.kind === 'program') return <>
    <Field id="ag-pgt" label="Program heading"><input id="ag-pgt" className="input" value={v.progTitle} onChange={setV('progTitle')} /></Field>
    <Field id="ag-pgi" label="Program description" hint="Each line becomes a paragraph."><textarea id="ag-pgi" className="input" rows={4} value={v.progIntro} onChange={setV('progIntro')} /></Field>
    <Field id="ag-pgl" label="“The Project shall include”" hint="One per line. Text before a colon is set in bold."><textarea id="ag-pgl" className="input" rows={5} value={v.progItems} onChange={setV('progItems')} /></Field>
  </>
  if (c.kind === 'phases') return <PhasesEditor doc={doc} up={up} />
  if (c.kind === 'excluded') return <ExcludedEditor doc={doc} up={up} ui={ui} patchUi={patchUi} />
  if (c.kind === 'fees') {
    const fee = +v.fee || 0
    // fee-by-phase keys: standard codes, and "x:<id>" for custom phases (they become custom phases on the project)
    const rowsOn = phaseRows(doc).filter((r) => r.p.on)
    const onCodes = rowsOn.map((r) => r.key)
    const nameOf = (k: string) => rowsOn.find((r) => r.key === k)?.name ?? PHN.find(([x]) => x === k)?.[1] ?? k
    const labelOf = (k: string) => k.startsWith('x:') ? (rowsOn.find((r) => r.key === k)?.ab || 'Custom') : k
    const split = doc.split
    const splitSum = split ? Math.round(onCodes.reduce((a, k) => a + (+split[k] || 0), 0) * 100) / 100 : 0
    const pctOf = (codes: string[]) => Math.round(codes.reduce((a, k) => a + (+(split?.[k] ?? 0) || 0), 0) * 100) / 100
    const STD: Record<string, number> = { CE: 10, SD: 15, DD: 20, CD: 40, BN: 5, PM: 0, CA: 20 }
    const startSplit = () => up((d) => {
      const byName = Object.fromEntries(PHN.map(([k, n]) => [n.toLowerCase(), k]))
      const one = d.pay.map((x) => (x.phases?.length === 1 ? x.phases[0] : byName[String(x.phase ?? '').trim().toLowerCase()]))
      if (d.pay.length && one.every(Boolean)) { d.split = Object.fromEntries(d.pay.map((x, i) => [one[i]!, String(+x.pct || 0)])); return }
      const base = onCodes.map((k) => [k, STD[k] ?? 0] as const), t = base.reduce((a, [, x]) => a + x, 0) || 1
      d.split = Object.fromEntries(base.map(([k, x]) => [k, String(Math.round(x / t * 10000) / 100)]))
    })
    // payment groupings: they only decide when the client pays; the phase fees stay as split above
    const preset = (mode: 'each' | 'two' | 'one') => up((d) => {
      // no split yet but one payment per phase: keep those phase values as the split before regrouping
      if (!d.split) {
        const byName = Object.fromEntries(PHN.map(([k, n]) => [n.toLowerCase(), k]))
        const one = d.pay.map((x) => (x.phases?.length === 1 ? x.phases[0] : byName[String(x.phase ?? '').trim().toLowerCase()]))
        if (d.pay.length && one.every(Boolean)) d.split = Object.fromEntries(d.pay.map((x, i) => [one[i]!, String(+x.pct || 0)]))
      }
      const pc = (codes: string[]) => d.split ? String(pctOf(codes)) : ''
      if (mode === 'each') d.pay = onCodes.map((k, i) => ({ label: `Payment ${i + 1}`, due: `Due at completion of ${nameOf(k)}`, phase: nameOf(k), pct: pc([k]) || String(Math.round(100 / onCodes.length * 100) / 100), phases: [k] }))
      else if (mode === 'one') d.pay = [{ label: 'Payment 1', due: 'Due at contract signing', phase: onCodes.map(nameOf).join(', '), pct: '100', phases: onCodes }]
      else {
        // first payment: phases up to about half the fee; second: the rest
        let run = 0; const first: string[] = []
        for (const k of onCodes) { if (first.length && run >= 50) break; first.push(k); run += +(d.split?.[k] ?? 0) || 0 }
        const rest = onCodes.filter((k) => !first.includes(k))
        const g2 = rest.length ? rest : []
        d.pay = d.split && g2.length
          ? [{ label: 'Payment 1', due: `Due at completion of ${nameOf(first[first.length - 1])}`, phase: first.map(nameOf).join(', '), pct: pc(first), phases: first },
             { label: 'Payment 2', due: `Due at completion of ${nameOf(g2[g2.length - 1])}`, phase: g2.map(nameOf).join(', '), pct: pc(g2), phases: g2 }]
          : [{ label: 'Payment 1 (Down Payment)', due: 'Due at contract signing', phase: '', pct: '50', phases: [] }, { label: 'Payment 2', due: 'Due prior to release of final drawings', phase: '', pct: '50', phases: [] }]
      }
    })
    const toggle = (i: number, k: string) => up((d) => {
      const ps = new Set(d.pay[i].phases ?? []); if (ps.has(k)) ps.delete(k); else ps.add(k)
      const codes = onCodes.filter((x) => ps.has(x))
      d.pay[i].phases = codes; d.pay[i].phase = codes.map(nameOf).join(', ')
      if (d.split && codes.length) d.pay[i].pct = String(pctOf(codes))
    })
    // leave a phase out of this agreement: the total drops by that phase's dollars; the other phases keep theirs
    const leaveOut = (k: string) => up((d) => { leaveOutKey(d, k) })
    const clash = onCodes.filter((k) => heldCtx.codes.includes(k))
    const covered = new Set(doc.pay.flatMap((p) => p.phases ?? []))
    const uncovered = split ? onCodes.filter((k) => (+split[k] || 0) > 0 && !covered.has(k)) : []
    return <>
      <Field id="ag-fee" label="Total fee ($)" hint={doc.cfee?.linked ? 'Architecture + consultants. Changing it changes the architecture fee.' : undefined}><input id="ag-fee" type="number" min={0} step={50} className="input" value={v.fee} onChange={(e) => { const val = e.target.value; up((d) => { d.v.fee = val; if (d.cfee?.linked) d.cfee.arch = String(r2((+val || 0) - d.cfee.items.reduce((a, x) => a + (+x.amount || 0), 0))) }) }} /></Field>
      <label className="row" style={{ gap: 8, fontSize: 13.5 }}><input type="checkbox" checked={!!doc.lockTotal} onChange={(e) => up((d) => { d.lockTotal = e.target.checked || undefined })} style={{ width: 18, height: 18 }} />
        <span><strong>Lock the total</strong> <span className="muted">· changes on the project’s Budget re-share this total instead of changing it</span></span></label>
      <ConsultantFees doc={doc} up={up} fee={fee} />

      {(doc.source || doc.detached) && <div className={'ag-source' + (doc.detached ? ' off' : '')}>
        {doc.detached
          ? <span>Set here, not linked to a calculation.{doc.source && <> (Started from “{doc.source.name}”, {money(doc.source.fee)}.)</>} The calculator won’t change it without asking.</span>
          : <span>Fee from calculation <strong>“{doc.source!.name}”</strong> ({money(doc.source!.fee)}). Updating that calculation and choosing Update proposal replaces it.</span>}
        {!doc.detached && <button type="button" className="linkbtn" onClick={() => up((d) => { d.detached = true })}>Disconnect</button>}
      </div>}
      {clash.length > 0 && <p className="err" role="alert" style={{ margin: 0, fontSize: 13 }}>{clash.join(', ')} {clash.length === 1 ? 'is' : 'are'} already in {heldCtx.titles.join('; ')} on this project. Leave {clash.length === 1 ? 'it' : 'them'} out of this agreement (× below){split ? '' : ' — split the fee by phase first'}; it can’t be published with {clash.length === 1 ? 'it' : 'them'}.</p>}
      <div className="ag-split">
        <strong style={{ fontSize: 14 }}>Fee by phase</strong>
        <p className="muted" style={{ margin: 0, fontSize: 12.5 }}>What each phase is worth. This sets the project’s phase fees (Overview, Budget, client portal). The payments below only group phases for billing.</p>
        {!split ? <button type="button" className="btn small secondary" onClick={startSplit}>Split the fee by phase</button> : <>
          {onCodes.map((k) => <div key={k} className="ag-split-row">
            <label htmlFor={'sp-' + k}><strong>{labelOf(k)}</strong> <span className="muted">{nameOf(k)}</span></label>
            <input id={'sp-' + k} type="number" min={0} max={100} step={1} className="input num" value={split[k] ?? '0'} onChange={(e) => {
              // phases can't add up to more than 100%: the most this one can take is what the others leave
              const room = Math.max(0, Math.round((100 - onCodes.filter((c) => c !== k).reduce((a, c) => a + (+(split[c] ?? 0) || 0), 0)) * 1e6) / 1e6)
              const typedWhole = e.target.value.replace(/\..*$/, '') // whole percentages only
              const val = +typedWhole > room ? String(Math.floor(room)) : typedWhole
              up((d) => { d.split = { ...(d.split ?? {}), [k]: val }
              d.pay.forEach((p) => { if ((p.phases?.length ?? 0) > 0) p.pct = String(Math.round((p.phases ?? []).reduce((a, c) => a + (+(d.split?.[c] ?? 0) || 0), 0) * 100) / 100) }) }) }} />
            <span className="num">{money(fee * (+split[k] || 0) / 100)}</span>
            {onCodes.length > 1 && <button type="button" className="ag-x" onClick={() => leaveOut(k)} aria-label={`Leave ${nameOf(k)} out of this agreement`} title={`Leave ${labelOf(k)} out of this agreement (the total drops by its fee)`}>×</button>}</div>)}
          <div className="ag-split-total"><span>Total</span><span className="num" style={{ color: Math.abs(splitSum - 100) < 0.01 ? undefined : RED }}>{splitSum}%</span><span className="num">{money(fee * splitSum / 100)}</span></div>
          {Math.abs(splitSum - 100) >= 0.01 && <p className="err" style={{ margin: 0, fontSize: 12.5 }}>The phases add up to {splitSum}%, not 100%.</p>}
          {PHN.some(([k]) => !doc.ph[k]?.on) && <p className="muted" style={{ margin: 0, fontSize: 12.5 }}>Not in this agreement: {PHN.filter(([k]) => !doc.ph[k]?.on).map(([k]) => k).join(', ')}. Turn a phase on in Section 2 to add it back. After this agreement is signed, add phases with Change fee on the project (the client signs it).</p>}
        </>}
      </div>

      <div className="row between" style={{ marginTop: 6 }}><strong style={{ fontSize: 14 }}>Payment schedule</strong></div>
      <div className="row" style={{ gap: 6 }} role="group" aria-label="Group payments">
        <button type="button" className="btn small secondary" onClick={() => preset('each')}>One per phase</button>
        <button type="button" className="btn small secondary" onClick={() => preset('two')}>Two payments</button>
        <button type="button" className="btn small secondary" onClick={() => preset('one')}>One payment</button>
      </div>
      {split && <p className="muted" style={{ margin: 0, fontSize: 12.5 }}>Tick the phases each payment covers; its % fills in from the phase fees. {uncovered.length > 0 && <span style={{ color: RED }}>Not in any payment yet: {uncovered.join(', ')}.</span>}</p>}
      {doc.pay.map((p, i) => { const set = (k: 'label' | 'due' | 'phase' | 'pct') => (e: React.ChangeEvent<HTMLInputElement>) => { const val = e.target.value; up((d) => {
          d.pay[i][k] = val
          // percentages stay tied: the balancing payment (the last one, or the one before it when editing the last) takes what's left of 100%
          if (k === 'pct' && d.pay.length > 1) {
            const j = i === d.pay.length - 1 ? i - 1 : d.pay.length - 1
            const others = d.pay.reduce((a, x, n) => (n === j ? a : a + (+x.pct || 0)), 0)
            d.pay[j].pct = String(Math.max(0, Math.round((100 - others) * 100) / 100))
          }
        }) }
        return (
          <div key={i} className="ag-f" style={{ border: '1px solid #e4e0d8', borderRadius: 8, padding: '8px 10px', background: '#fff' }}>
            <div style={{ display: 'grid', gridTemplateColumns: 'minmax(0,1fr) 70px', gap: 8 }}>
              <Field id={'pl-' + i} label="Payment"><input id={'pl-' + i} className="input" value={p.label} onChange={set('label')} /></Field>
              <Field id={'pc-' + i} label={doc.pay.length > 1 && i === doc.pay.length - 1 ? '% (balance)' : '%'}><input id={'pc-' + i} type="number" min={0} max={100} className="input" value={p.pct} onChange={set('pct')} /></Field>
            </div>
            <Field id={'pd-' + i} label="When due"><input id={'pd-' + i} className="input" value={p.due} onChange={set('due')} /></Field>
            <div className="ag-chips" role="group" aria-label={`Phases in ${p.label || 'this payment'}`}>
              {onCodes.map((k) => <button key={k} type="button" aria-pressed={(p.phases ?? []).includes(k)} onClick={() => toggle(i, k)} title={nameOf(k)}>{labelOf(k)}</button>)}
            </div>
            <Field id={'pp-' + i} label="Phases covered (as printed)"><input id={'pp-' + i} className="input" value={p.phase} onChange={set('phase')} /></Field>
            <div className="row between"><strong className="num" style={{ fontSize: 14 }}>{money(fee * (+p.pct || 0) / 100)}</strong>
              <RowMenu label={`Actions for ${p.label || 'payment'}`} items={[{ label: 'Remove payment', danger: true, onSelect: () => up((d) => { d.pay.splice(i, 1) }) }]} /></div>
          </div>) })}
      <div><button type="button" className="btn small secondary" onClick={() => up((d) => { d.pay.push({ label: `Payment ${d.pay.length + 1}`, due: 'Due ', phase: '', pct: '0', phases: [] }) })}>+ Add payment</button></div>
    </>
  }
  if (c.kind === 'rates') return <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3,1fr)', gap: 8 }}>
    {([['rP', 'Principal'], ['rPA', 'Proj. Arch.'], ['rD', 'Designer']] as const).map(([k, l]) => <Field key={k} id={'ag-' + k} label={l + ' $/hr'}><input id={'ag-' + k} type="number" className="input" value={v[k]} onChange={setV(k)} /></Field>)}
    <div style={{ gridColumn: '1 / -1' }}><Field id="ag-cmult" label="Consultants’ additional services ×" hint={(hasConsultants(v.consultants) ? 'Printed in 8.1 as their bill plus ' : 'Once consultants are listed in 2.3, 8.1 prints their bill plus ') + markupText(v.cMult) + '.'}><input id="ag-cmult" className="input num" style={{ maxWidth: 120 }} inputMode="decimal" value={v.cMult ?? ''} placeholder="1.15" onChange={setV('cMult')} /></Field></div>
  </div>
  if (c.kind === 'dispute') return <Field id="ag-dis" label="After mediation"><select id="ag-dis" className="input" value={v.dispute} onChange={setV('dispute')}><option value="a">(a) Arbitration</option><option value="b">(b) Litigation</option></select></Field>
  return null
}

// ---------------------------------------------------------------- document
/** Consultant multiplier as a markup: 1.15 → "fifteen percent (15%)"; 1.125 → "12.5%". */
const markupText = (m?: string) => {
  const pct = Math.round(((Number(m) >= 1 ? Number(m) : 1.15) - 1) * 1000) / 10
  const P: Record<number, string> = { 5: 'five', 10: 'ten', 12: 'twelve', 15: 'fifteen', 18: 'eighteen', 20: 'twenty', 25: 'twenty-five', 30: 'thirty', 35: 'thirty-five', 40: 'forty', 50: 'fifty' }
  return P[pct] ? `${P[pct]} percent (${pct}%)` : `${pct}%`
}
/** Consultants are listed in 2.3 (anything but blank or N/A). */
const hasConsultants = (x?: string) => !!x && !/^\s*(n\/?a|none)\.?\s*$/i.test(x)
type Seg = { t: string; k: Run['k']; fp?: string }
/** Client e-signature on the document: initials per section, the Owner signature, and (once signed) the audit certificate. */
export type SignView = { initials: Record<string, string>; initImg: string | null; sigImg: string | null; name: string; title?: string | null; date: string | null
  onInitial?: (sec: number) => void; onSign?: () => void
  cert?: { email: string; signedAt: string; ip: string | null; ua: string | null; hash: string; method: string; publishedAt: string | null } }
const stamp = (iso: string) => new Date(iso).toLocaleString('en-US', { timeZone: 'America/Chicago', month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit', second: '2-digit', timeZoneName: 'short' })

export function Document({ tocPages, logo, doc, model, draft, showMarks, changesIn, onOpen, breaks, onToggleBreak, sign }: { tocPages: Record<number, number>; logo: string; doc: DocState; model: ReturnType<typeof build>; draft: boolean; showMarks: boolean; changesIn: string; onOpen: (sec: number, cl: string) => void
  breaks: string[]; onToggleBreak: (id: string) => void; sign?: SignView }) {
  // Manual page breaks: "s3" = before Section 3, "c2.5" = before clause 2.5. Controls are screen-only (.ag-pb-ui).
  const hasBreak = (id: string) => breaks.includes(id)
  const BreakUI = ({ id, what }: { id: string; what: string }) => hasBreak(id)
    ? <div className="ag-pb-ui ag-pb-on no-print"><span>Page break</span><button type="button" onClick={() => onToggleBreak(id)} aria-label={`Remove page break before ${what}`}>Remove</button></div>
    : <button type="button" className="ag-pb-ui ag-pb-add no-print" onClick={() => onToggleBreak(id)} aria-label={`Insert page break before ${what}`}>↧ Page break before</button>
  const v = doc.v
  const FP = model.FP
  const longDate = longDateOf(v.date)

  const br2 = doc.br === 2
  /** agreements edited from Dec 8, 2026 print line for line: a return is a new line, a blank line is one empty line */
  const lineStyle = (i: number, n: number) => (br2 ? { margin: i === n - 1 ? '0 0 10px' : 0 } : undefined)
  const toParas = (runs: Run[], force = false) => {
    const sm = force || showMarks
    const paras: Seg[][] = [[]]
    // Runs are single words; rejoin neighbours of the same kind so "{Project name}" matches as one placeholder.
    const merged: Run[] = []
    runs.forEach((r) => {
      const last = merged[merged.length - 1]
      if (last && r.t !== '\n' && last.t !== '\n' && last.k === r.k) last.t += r.t
      else merged.push({ ...r })
    })
    merged.forEach((r) => {
      if (r.t === '\n') { if (!(r.k === 'del' && !sm)) paras.push([]); return }
      if (r.k === 'del' && !sm) return
      r.t.split(/(\{[^}]+\})/).filter((x) => x !== '').forEach((piece) => {
        const m = /^\{([^}]+)\}$/.exec(piece)
        paras[paras.length - 1].push(m && FP[m[1]] ? { t: piece, k: r.k, fp: m[1] } : { t: piece, k: r.k })
      })
    })
    // a blank line between paragraphs prints as an empty line; leading/trailing blank lines are dropped
    if (!br2) return paras.filter((p) => p.length)
    while (paras.length && !paras[0].length) paras.shift()
    while (paras.length && !paras[paras.length - 1].length) paras.pop()
    return paras.map((p) => (p.length ? p : [{ t: '\u00a0', k: 'same' as const }]))
  }
  const Segs = ({ segs, force = false, onClick }: { segs: Seg[]; force?: boolean; onClick?: () => void }) => <>{segs.map((s, i) => {
    const sm = force || showMarks
    const deco = s.k === 'add' ? (sm ? 'underline' : 'none') : s.k === 'del' ? 'line-through' : 'none'
    const color = s.k === 'add' && draft && sm ? BLUE : s.k === 'del' && draft ? '#6b7280' : undefined
    if (s.fp) {
      const val = FP[s.fp][1]
      return <span key={i} className="ag-fp" onClick={onClick} style={{ background: draft ? (val ? '#e4e4e4' : '#fde7c4') : 'transparent', textDecoration: deco, color: val ? color : (draft ? '#8a4b00' : RED), fontStyle: val ? 'normal' : 'italic' }}>{val || `[${s.fp}]`}</span>
    }
    return <span key={i} onClick={onClick} style={{ textDecoration: deco, color, cursor: draft && onClick ? 'pointer' : undefined }}>{s.t}</span>
  })}</>
  const runsOf = (c: CView): Run[] => c.added ? tok(c.cur, br2).map((t) => ({ t, k: 'add' as const })) : c.modified ? diff(c.std, c.cur, br2) : tok(c.cur, br2).map((t) => ({ t, k: 'same' as const }))
  const pad = (segs: Seg[]) => /^\([a-z]\)/.test(segs.map((s) => s.t).join('').trim()) ? 28 : 0
  const fee = model.fee
  /** a payment's dollars: in a chip-built schedule the sum of its phases' shares of the fee (exact); otherwise its % of the fee */
  const chipBuilt = doc.pay.length > 0 && doc.pay.every((x) => (x.phases?.length ?? 0) > 0) // every row built from phase chips (else hand-written: its % rules)
  const payAmount = (p: { pct: string; phases?: string[] }) => chipBuilt && p.phases?.length && doc.split
    ? Math.round(p.phases.reduce((a, k) => a + fee * (+(doc.split?.[k] ?? 0) || 0) / 100, 0) * 100) / 100
    : fee * (+p.pct || 0) / 100
  const struck = (on: boolean) => (on ? {} : { color: RED, textDecoration: 'line-through', textDecorationColor: RED })

  const Initial = ({ n }: { n: number }) => {
    const at = sign?.initials[String(n)]
    return <p style={{ margin: '14px 0 18px', textAlign: 'right' }}>Initial: <span className="ag-f-initial" style={{ display: 'inline-block', width: 120, height: 30, verticalAlign: 'bottom', borderBottom: '1px solid #000', textAlign: 'center', position: 'relative' }}>
      {at && sign?.initImg ? <img src={sign.initImg} alt="Owner initials" title={`Initialed ${stamp(at)}`} style={{ position: 'absolute', left: 0, right: 0, bottom: 1, margin: '0 auto', maxWidth: 110, maxHeight: 30 }} />
        : sign?.onInitial ? <button type="button" className="ag-sign-btn no-print" onClick={() => sign.onInitial!(n)}>Initial here</button> : '\u00a0'}</span></p>
  }

  const special = (c: CView) => {
    if (c.kind === 'program') return (
      <div style={{ margin: '8px 0 8px 28px' }}>
        {v.progTitle && <p className="ag-hd" style={{ fontWeight: 700 }}>{v.progTitle}</p>}
        {(br2 ? paras(v.progIntro) : lines(v.progIntro)).map((t, i, a) => <p key={i} style={lineStyle(i, a.length)}>{t}</p>)}
        {lines(v.progItems).length > 0 && <><p>The Project shall include:</p>
          <ul>{lines(v.progItems).map((x, i) => { const k = x.indexOf(':'); return <li key={i}>{k > 0 ? <><strong>{x.slice(0, k + 1)}</strong>{x.slice(k + 1)}</> : x}</li> })}</ul></>}
      </div>)
    if (c.kind === 'phases') return numberedPhases(doc).filter((r) => r.shown || draft).map((r) => {
      const p = r.p
      const rep = (x: string) => x.replace(/\[meetings\]/g, words(p.meet, br2)).replace(/\[revisions\]/g, words(p.rev, br2))
      return (
        <div key={r.key} className={'ag-keep ag-ph-doc' + (hasBreak('p' + r.key) ? ' ag-pagebreak' : '')} style={{ margin: '10px 0 0 24px', position: 'relative', ...(p.on || !draft ? {} : struck(false)) }}>
          <BreakUI id={'p' + r.key} what={`${r.label || 'phase'} ${r.name}`} />
          <p className="ag-hd" style={{ fontWeight: 700 }}>{r.label || '2.11.—'} {r.name.toUpperCase()}{r.ab && ` (${r.ab})`}{!p.on && (draft ? ' — not included' : <span className="ag-nb" style={{ fontWeight: 400 }}> Intentionally omitted.</span>)}</p>
          {p.on && <div style={{ display: 'grid', gridTemplateColumns: '2.1fr 1fr', border: '1px solid #000', marginBottom: 10 }}>
            <div className="ag-hd" style={{ padding: '4px 8px', borderRight: '1px solid #000', borderBottom: '1px solid #000', textAlign: 'center', fontWeight: 700 }}>SCOPE</div>
            <div className="ag-hd" style={{ padding: '4px 8px', borderBottom: '1px solid #000', textAlign: 'center', fontWeight: 700 }}>DELIVERABLES</div>
            <ul style={{ margin: 0, padding: '8px 10px 8px 26px', borderRight: '1px solid #000' }}>{lines(p.scope).map((x, k) => <li key={k}>{rep(x)}</li>)}</ul>
            <ul style={{ margin: 0, padding: '8px 10px 8px 26px' }}>{lines(p.deliv).map((x, k) => <li key={k}>{x}</li>)}</ul>
          </div>}
          {p.on && (br2 ? paras(p.note ?? '') : lines(p.note ?? '')).map((x, k, a) => <p key={'n' + k} style={lineStyle(k, a.length)}>{rep(x)}</p>)}
        </div>)
    })
    if (c.kind === 'excluded') return <ul>{doc.ex.filter((x) => x.on || draft).map((x, i) => <li key={i} style={struck(x.on)}>{x.t}</li>)}</ul>
    if (c.kind === 'fees') return (
      <div style={{ margin: '6px 0 10px', border: '1px solid #000', borderBottom: 0 }}>
        {doc.pay.map((p, i) => (
          <div key={i} style={{ display: 'grid', gridTemplateColumns: 'minmax(0,1fr) 60px 110px', borderBottom: '1px solid #000' }}>
            <div style={{ padding: '5px 8px' }}><strong>{p.label}{p.due && <> - <em>{p.due}</em></>}</strong>{p.phase && <><br />Phase: {p.phase}</>}</div>
            <div className="num" style={{ padding: '5px 8px', borderLeft: '1px solid #000', textAlign: 'right', fontWeight: 700 }}>{Math.round((+p.pct || 0) * 100) / 100}%</div>
            <div className="num" style={{ padding: '5px 8px', borderLeft: '1px solid #000', textAlign: 'right' }}>{money(payAmount(p))}</div>
          </div>))}
        <div className="ag-hd" style={{ display: 'grid', gridTemplateColumns: 'minmax(0,1fr) 60px 110px', borderBottom: '1px solid #000', fontWeight: 700 }}>
          <div style={{ padding: '5px 8px', textAlign: 'right' }}>Total Fee:</div>
          <div className="num" style={{ padding: '5px 8px', borderLeft: '1px solid #000', textAlign: 'right', color: Math.abs(model.pctSum - 100) < 0.01 ? undefined : RED }}>{Math.round(model.pctSum * 100) / 100}%</div>
          <div className="num" style={{ padding: '5px 8px', borderLeft: '1px solid #000', textAlign: 'right' }}>{money(fee)}</div>
        </div>
        {(() => { const its = (doc.cfee?.show ? doc.cfee.items : []).filter((x) => x.label.trim() && +x.amount > 0); if (!its.length) return null
          const sum = its.reduce((a, x) => a + (+x.amount || 0), 0)
          return <p style={{ margin: 0, padding: '6px 8px', borderBottom: '1px solid #000' }}>The Total Fee includes {its.map((x) => `${x.label.trim()}, ${money(+x.amount)}`).join('; ')}; and the Architect’s services, {money(fee - sum)}.</p> })()}
      </div>)
    if (c.kind === 'dispute') return <>
      {(v.dispute === 'a' || draft) && <p style={{ paddingLeft: 28, ...struck(v.dispute === 'a') }}>{v.dispute === 'a' ? '☒' : '☐'} (a) Arbitration: by binding arbitration administered by the AAA in accordance with the AAA Construction Industry Arbitration Rules in effect on the date of the request for arbitration; or</p>}
      {(v.dispute === 'b' || draft) && <p style={{ paddingLeft: 28, ...struck(v.dispute === 'b') }}>{v.dispute === 'b' ? '☒' : '☐'} (b) Litigation: in a court of competent jurisdiction.</p>}
    </>
    if (c.kind === 'rates') return (<>
      <table className="ag-tbl" style={{ width: 360 }}>
        <thead><tr className="ag-hd"><th>Role</th><th>Hourly Rate</th></tr></thead>
        <tbody>{[['Principal', v.rP], ['Project Architect', v.rPA], ['Designer', v.rD]].map(([r, x]) => <tr key={r}><td>{r}</td><td className="num">{money(x)}/hr</td></tr>)}</tbody>
      </table>{hasConsultants(v.consultants) && <p style={{ marginTop: 10 }}>Additional Services provided by the Architect’s consultants shall be compensated at the amounts billed to the Architect for such services plus <span className="ag-fp" style={{ background: draft ? '#e4e4e4' : 'transparent' }}>{markupText(v.cMult)}</span> for the Architect’s coordination and administration.</p>}</>)
    if (c.kind === 'prints') return <>
      <table className="ag-tbl" style={{ width: 460 }}>
        <thead><tr className="ag-hd"><th>Size</th><th>Color</th><th>Black &amp; White</th></tr></thead>
        <tbody>{[['11” x 17”', 2, 1], ['18” x 24”', 5, 2], ['24” x 36”', 10, 5], ['36” x 48”', 20, 10]].map(([s, c1, c2]) => <tr key={s as string}><td>{s}</td><td>${c1} / per sheet</td><td>${c2} / per sheet</td></tr>)}</tbody>
      </table>
      <p>No expense beyond the compensation mentioned above (<span className="ag-fp" style={{ background: draft ? '#e4e4e4' : 'transparent' }}>{money(fee)}</span>) will be incurred by the Owner unless the Owner approves a written proposal for Additional Services from the Architect. No Additional Services will be performed by the Architect without such written consent.</p>
    </>
    return null
  }

  const report = model.changes
  const notice = report.length
    ? `This Agreement is based on the Abaya Design Studio standard form. ${report.length} ${report.length === 1 ? 'change was' : 'changes were'} made to the standard text${changesIn === 'text' ? '; additions are underlined and deletions are struck through, and every change is also listed' : '; every change is listed'} in the Modifications Report at the end of this document.`
    : 'This Agreement uses the Abaya Design Studio standard form without changes to its text.'
  const fpStyle = (val: string) => ({ background: draft ? (val ? '#e4e4e4' : '#fde7c4') : 'transparent', fontStyle: val ? 'normal' : 'italic', color: val ? undefined : (draft ? '#8a4b00' : RED) })

  return (
    <article className="ag-doc" aria-label="Agreement">
      <header style={{ display: 'flex', alignItems: 'center', gap: 16, paddingBottom: 18, borderBottom: RULE }}>
        {logo
          ? <div style={{ height: 74, flex: 'none', display: 'flex', alignItems: 'center' }}><img src={logo} alt="Abaya Design Studio" style={{ display: 'block', height: 'auto', width: 'auto', maxWidth: 260, maxHeight: 74 }} /></div>
          : <div style={{ width: 170, height: 74, flex: 'none', background: '#02253d', color: '#ede6d6', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', fontFamily: "'EB Garamond', Georgia, serif" }}>
              <span style={{ fontSize: 26, letterSpacing: '.18em' }}>ABAYA</span><span style={{ fontSize: 9, letterSpacing: '.32em' }}>DESIGN STUDIO</span></div>}
        <div style={{ fontSize: 12, lineHeight: 1.35 }}><strong className="ag-hd">{v.firmName || FIRM_NAME_BEFORE_2026_12}</strong><br />215 S Denton Tap Road, Suite 215<br />Coppell, Texas 75019<br />info@abayadesignstudio.com<br />Abayadesignstudio.com</div>
      </header>
      {changesIn !== 'none' && <div style={{ margin: '14px 0 0', padding: '8px 10px', border: '1px solid #000', fontSize: 11, lineHeight: 1.35 }}><strong>MODIFICATIONS:</strong> {notice}</div>}
      <h1 style={{ margin: '18px 0 0', fontSize: 19 }}>Standard Agreement between Owner and Architect</h1>
      <p style={{ margin: '2px 0 16px', fontStyle: 'italic', fontSize: 15 }}>This Agreement is made <span className="ag-fp" style={fpStyle(longDate)}>{longDate || '[Agreement date]'}</span> between…</p>
      <div style={{ display: 'grid', gridTemplateColumns: '1.1fr 1fr', gap: 24, fontSize: 12.5 }}>
        <div><p className="ag-hd" style={{ margin: '0 0 4px', fontWeight: 700 }}>Owner:</p>
          <table className="ag-box"><tbody>
            <tr><td className="k">Name</td><td>{v.ownerName || <em style={fpStyle('')}>[Owner name]</em>}</td></tr>
            <tr><td className="k">Business Address:</td><td>{lines(v.ownerAddr).map((t, i) => <div key={i}>{t}</div>)}</td></tr>
            <tr><td className="k">Telephone</td><td>{v.ownerPhone}</td></tr>
            <tr><td className="k">Email</td><td>{lines(v.ownerEmail).map((t, i) => <div key={i}>{t}</div>)}</td></tr>
          </tbody></table></div>
        <div><p className="ag-hd" style={{ margin: '0 0 4px', fontWeight: 700 }}>Architect:</p>
          <p style={{ margin: 0 }}><u>Name:</u> {v.firmName || FIRM_NAME_BEFORE_2026_12}<br /><u>Business Address:</u> 215 S Denton Tap Rd, Suite 215, Coppell, Texas 75019</p>
          {lines(v.archContacts).map((t, i) => <div key={i}>{t}</div>)}</div>
      </div>
      <p className="ag-hd" style={{ margin: '16px 0 6px', fontStyle: 'italic', fontWeight: 700 }}>For the Project…</p>
      <p className="ag-hd" style={{ margin: '0 0 4px', fontWeight: 700 }}>Project:</p>
      <table className="ag-box" style={{ fontSize: 12.5, maxWidth: 520 }}><tbody>
        <tr><td className="k">Name:</td><td>{v.projName}</td></tr><tr><td className="k">Address:</td><td>{v.projAddr}</td></tr>
        <tr><td className="k">Size:</td><td>{v.projSize}</td></tr><tr><td className="k">Type:</td><td>{v.projTypeText || typeNames(v.projType)}</td></tr>
      </tbody></table>

      <h2 style={{ margin: '30px 0 8px', paddingTop: 14, borderTop: RULE, textAlign: 'center', fontSize: 13 }}>TABLE OF CONTENTS</h2>
      <ol style={{ listStyle: 'none', margin: '0 0 10px', padding: 0, fontSize: 12 }}>
        {model.secs.map((s) => { const all = s.clauses.length > 0 && s.clauses.every((c) => c.off)
          return <li key={s.n} className="ag-toc" style={all && draft ? struck(false) : undefined}>
            <span>SECTION {s.n} - {s.title}</span><span className="ag-toc-dots" aria-hidden="true" /><span className="ag-toc-pg" data-toc={s.n}>{tocPages[s.n] ?? ''}</span></li> })}
      </ol>
      {(doc.abbr ?? []).some((x) => x.k.trim()) && <div className="ag-keep">
        <h2 style={{ margin: '22px 0 8px', paddingTop: 14, borderTop: RULE, textAlign: 'center', fontSize: 13 }}>ABBREVIATIONS</h2>
        {(() => {
          const its = (doc.abbr ?? []).filter((x) => x.k.trim()), cols = abbrCols(doc), per = Math.ceil(its.length / cols)
          const groups = cols === 2 ? [its.slice(0, per), its.slice(per)] : [its]
          return <div style={{ display: 'grid', gridTemplateColumns: cols === 2 ? '1fr 1fr' : '1fr', columnGap: 28 }}>
            {groups.map((g, gi) => <table key={gi} className="ag-abbr" style={{ width: '100%', borderCollapse: 'collapse', fontSize: 12, alignSelf: 'start' }}><tbody>
              {g.map((x, i) => <tr key={i}><td style={{ width: 64, padding: '2px 8px 2px 0', fontWeight: 700, verticalAlign: 'top' }}>{x.k}</td><td style={{ padding: '2px 0' }}>{x.v}</td></tr>)}
            </tbody></table>)}
          </div>
        })()}
      </div>}

      {model.secs.map((s) => {
        const all = s.clauses.length > 0 && s.clauses.every((c) => c.off)
        return (
          <section key={s.n} data-sec={s.n} className={'ag-sec' + (hasBreak('s' + s.n) ? ' ag-pagebreak' : '')} style={{ marginTop: 24, position: 'relative' }}>
            <BreakUI id={'s' + s.n} what={`Section ${s.n}`} />
            <h2 style={{ margin: '0 0 12px', paddingBottom: 6, borderBottom: RULE, textAlign: 'center', fontSize: 14.5, ...(all && draft ? struck(false) : {}) }}>SECTION {s.n} - {s.title}</h2>
            {s.clauses.map((c) => {
              const omittedFinal = c.off && !draft
              const bar = draft && (c.modified || c.added || c.off) ? (c.off ? RED : BLUE) : 'transparent'
              const open = () => onOpen(s.n, c.id)
              const titleSegs = toParas(tok(c.title).map((t) => ({ t, k: c.added ? 'add' as const : 'same' as const })))[0] || []
              return (
                <div key={c.id} data-cl={c.id} className={'ag-clause' + (hasBreak('c' + c.id) ? ' ag-pagebreak' : '')} style={{ marginLeft: c.sub ? 9 : -13, borderLeftColor: bar, ...(c.off && draft ? struck(false) : {}) }}>
                  <BreakUI id={'c' + c.id} what={`clause ${c.num}`} />
                  <p className="ag-ct" style={{ margin: '0 0 2px', fontWeight: 700 }}><span onClick={open} style={{ cursor: 'pointer' }}>{c.num}</span> <Segs segs={titleSegs} onClick={open} />{omittedFinal && <span className="ag-nb" style={{ fontWeight: 400 }}> Intentionally omitted.</span>}</p>
                  {!omittedFinal && <>
                    {toParas(runsOf(c)).map((segs, i, a) => <p key={i} style={{ paddingLeft: pad(segs), ...lineStyle(i, a.length) }}><Segs segs={segs} onClick={open} /></p>)}
                    {special(c)}
                  </>}
                </div>)
            })}
            {/* every section gets an Owner initial line, so each one is acknowledged */}
            <Initial n={s.n} />
          </section>)
      })}

      <div style={{ marginTop: 26, paddingTop: 16, borderTop: RULE, display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 30 }}>
        <div><p>Date: {longDate}</p><div style={{ height: 64, position: 'relative' }}>{v.archSig && <img src={v.archSig} alt="Architect signature" style={{ position: 'absolute', left: 4, bottom: 0, maxWidth: 226, maxHeight: 62 }} />}</div><p style={{ margin: 0, borderTop: '1px solid #000', paddingTop: 4, width: 230 }}>{v.signer}</p></div>
        <div><p>Date: {sign?.date ? longDateOf(sign.date.slice(0, 10)) : sign ? '' : longDate}</p>
          <div style={{ height: 64, position: 'relative' }}>{sign?.sigImg ? <img src={sign.sigImg} alt="Owner signature" style={{ position: 'absolute', left: 4, bottom: 0, maxWidth: 226, maxHeight: 62 }} />
            : sign?.onSign ? <button type="button" className="ag-sign-btn big no-print" style={{ position: 'absolute', left: 0, bottom: 6 }} onClick={sign.onSign}>Sign here</button> : null}</div>
          <p className="ag-f-osig" style={{ margin: '0 0 30px', borderTop: '1px solid #000', paddingTop: 4 }}>Owner (Signature)</p>
          {sign?.sigImg && sign.name && <p style={{ margin: '0 0 2px' }}>{sign.name}{sign.title ? `, ${sign.title}` : ''}</p>}
          <p className="ag-f-oprint" style={{ margin: 0, borderTop: '1px solid #000', paddingTop: 4 }}>Owner (Print)</p></div>
      </div>
      <p style={{ margin: '18px 0 0', textAlign: 'center', fontStyle: 'italic' }}>If you have any further questions, please do not hesitate to contact us!</p>
      <p className="ag-hd" style={{ margin: '6px 0 0', paddingTop: 6, borderTop: RULE, textAlign: 'center', fontWeight: 700 }}>END OF DOCUMENT</p>

      {sign?.cert && (
        <section aria-label="Certificate of signing" className="ag-pagebreak" style={{ marginTop: 36, paddingTop: 18, borderTop: RULE, breakBefore: 'page', fontSize: 12 }}>
          <h2 style={{ margin: '0 0 8px', paddingBottom: 6, borderBottom: RULE, textAlign: 'center', fontSize: 14.5 }}>CERTIFICATE OF ELECTRONIC SIGNATURE</h2>
          <p>This Agreement was signed electronically in the Abaya Design Studio client portal. The signer consented to sign electronically and initialed each section before signing.</p>
          <table className="ag-box" style={{ width: '100%' }}><tbody>
            <tr><td className="k">Signer</td><td>{sign.name}{sign.title ? `, ${sign.title}` : ''}</td></tr>
            <tr><td className="k">Signed in as</td><td>{sign.cert.email} (portal sign-in by email)</td></tr>
            {sign.cert.publishedAt && <tr><td className="k">Sent for signature</td><td>{stamp(sign.cert.publishedAt)}</td></tr>}
            {Object.entries(sign.initials).sort((a, b) => +a[0] - +b[0]).map(([n, at]) => <tr key={n}><td className="k">Section {n} initialed</td><td>{stamp(at)}</td></tr>)}
            <tr><td className="k">Signed</td><td>{stamp(sign.cert.signedAt)}</td></tr>
            <tr><td className="k">Signature</td><td>{sign.cert.method === 'style' ? 'Typed name in a chosen style' : sign.cert.method === 'draw' ? 'Drawn by the signer' : 'Image uploaded by the signer'}
              {sign.sigImg && <img src={sign.sigImg} alt="" style={{ display: 'block', maxHeight: 40, marginTop: 4 }} />}</td></tr>
            <tr><td className="k">IP address</td><td>{sign.cert.ip || '—'}</td></tr>
            <tr><td className="k">Device</td><td style={{ wordBreak: 'break-word' }}>{sign.cert.ua || '—'}</td></tr>
            <tr><td className="k">Document fingerprint (SHA-256)</td><td style={{ wordBreak: 'break-all', fontFamily: 'monospace', fontSize: 10.5 }}>{sign.cert.hash}</td></tr>
          </tbody></table>
          <p style={{ marginTop: 8 }}><em>The fingerprint was recorded when the Agreement was sent and checked again at signing; any change to the text would change it.</em></p>
        </section>)}

      {!draft && changesIn !== 'none' && report.length > 0 && (
        <section aria-label="Modifications report" className="ag-pagebreak" style={{ marginTop: 36, paddingTop: 18, borderTop: RULE, breakBefore: 'page' }}>
          <h2 style={{ margin: '0 0 8px', paddingBottom: 6, borderBottom: RULE, textAlign: 'center', fontSize: 14.5 }}>MODIFICATIONS REPORT</h2>
          <p style={{ textAlign: 'center', fontSize: 12 }}><em>Changes to the Abaya Design Studio standard form text. Additions are underlined; deletions are struck through.</em></p>
          {report.map((c) => (
            <div key={c.id} style={{ margin: '0 0 12px' }}>
              <p className="ag-hd" style={{ margin: '0 0 2px', fontWeight: 700 }}>{c.num} {c.title.replace(/\{[^}]+\}/g, '…')}</p>
              <p style={{ margin: '0 0 4px', fontStyle: 'italic' }}>{c.off ? 'Deleted in full (intentionally omitted).' : c.added ? 'Added (not part of the standard form):' : 'Standard text revised:'}</p>
              {!c.off && toParas(runsOf(c), true).map((segs, i) => <p key={i} style={{ paddingLeft: 18 }}><Segs segs={segs} force /></p>)}
            </div>))}
        </section>)}
    </article>
  )
}

