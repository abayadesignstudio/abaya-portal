import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { useAuth } from '../lib/auth'
import { useLoad, must } from '../lib/useQuery'
import AgreementGlance from './AgreementGlance'
import { GLANCE_SELECT, phaseTerms, type Glance } from '../lib/agreementGlance'
import { supabase } from '../lib/supabase'

/** Link to an agreement's signed scan in the private 'agreements' bucket (a one-hour link). */
export function SignedCopyLink({ path, className = 'btn secondary', label = 'View signed copy' }: { path: string; className?: string; label?: string }) {
  const [url, setUrl] = useState<string | null>(null)
  const [err, setErr] = useState(false)
  useEffect(() => {
    let live = true
    supabase.storage.from('agreements').createSignedUrl(path, 3600).then(({ data, error }) => { if (live) { setUrl(data?.signedUrl ?? null); setErr(!!error) } })
    return () => { live = false }
  }, [path])
  if (err) return <span className="err" style={{ fontSize: 13 }}>The signed copy couldn’t be opened.</span>
  return <a className={className} href={url ?? undefined} aria-disabled={!url} target="_blank" rel="noreferrer">{label}</a>
}

/** Admin: the client signed a printed copy. Upload the scan; the agreement becomes signed exactly as if signed in the portal. */
export function PaperSignature({ agreementId, onDone }: { agreementId: string; onDone: (r: { signed_at: string; signed_copy: string; paper_signer: string }) => void }) {
  const today = new Date().toLocaleDateString('en-CA')
  const [open, setOpen] = useState(false)
  const [file, setFile] = useState<File | null>(null)
  const [who, setWho] = useState('')
  const [on, setOn] = useState(today)
  const [same, setSame] = useState(false)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState('')
  if (!open) return <button type="button" className="btn small secondary" onClick={() => setOpen(true)}>Signed on paper? Record signed copy…</button>
  const save = async (e: React.FormEvent) => {
    e.preventDefault(); setErr('')
    if (!file) return setErr('Choose the signed scan (PDF or photo).')
    if (!who.trim()) return setErr('Enter who signed it.')
    if (!same) return setErr('Confirm the signed copy matches this agreement.')
    setBusy(true)
    const ext = (file.name.split('.').pop() || 'pdf').toLowerCase().replace(/[^a-z0-9]/g, '') || 'pdf'
    const path = `${agreementId}/signed-${Date.now()}.${ext}`
    const up = await supabase.storage.from('agreements').upload(path, file, { contentType: file.type || 'application/pdf', upsert: false })
    if (up.error) { setBusy(false); return setErr(up.error.message) }
    const { data, error } = await supabase.rpc('record_paper_signature', { p_id: agreementId, p_path: path, p_signer: who.trim(), p_signed_on: on })
    setBusy(false)
    if (error) { await supabase.storage.from('agreements').remove([path]); return setErr(error.message) }
    onDone({ signed_at: String(data), signed_copy: path, paper_signer: who.trim() })
  }
  return (
    <form onSubmit={save} className="stack" style={{ gap: 8, fontSize: 13 }} aria-label="Record signed copy">
      <strong>Record a signed copy</strong>
      <span className="muted">For an agreement the client signed in person. It counts as signed: this agreement’s phase fees and payment schedule lock to the project, and the client sees the scan in their portal.</span>
      <label className="stack" style={{ gap: 4 }}><span className="l">Signed scan (PDF or photo)</span>
        <input type="file" accept="application/pdf,image/*" onChange={(e) => setFile(e.target.files?.[0] ?? null)} /></label>
      <label className="stack" style={{ gap: 4 }}><span className="l">Signed by</span>
        <input className="input" value={who} onChange={(e) => setWho(e.target.value)} placeholder="Client’s full name" /></label>
      <label className="stack" style={{ gap: 4 }}><span className="l">Date signed</span>
        <input className="input" type="date" value={on} max={today} onChange={(e) => setOn(e.target.value)} /></label>
      <label className="row" style={{ gap: 8, alignItems: 'flex-start' }}><input type="checkbox" checked={same} onChange={(e) => setSame(e.target.checked)} />
        <span>The signed copy is this agreement, unchanged: no handwritten edits to fees, phases or terms.</span></label>
      {err && <p className="err" role="alert" style={{ margin: 0 }}>{err}</p>}
      <div className="row" style={{ gap: 8 }}>
        <button type="submit" className="btn small" disabled={busy}>{busy ? 'Recording…' : 'Record as signed'}</button>
        <button type="button" className="linkbtn" onClick={() => setOpen(false)}>Cancel</button></div>
    </form>)
}

type Ag = { id: string; title: string; status: string; signed_at: string | null; signed_copy: string | null; paper_signer: string | null; total_fee: number | null }
/** Project → Contract tab: the project's agreements, their signatures, and (admins) recording a copy signed on paper. */
export function ProjectSignedAgreements({ projectId, onChanged }: { projectId: string; onChanged?: () => void }) {
  const admin = useAuth().profile?.role === 'admin'
  const d = useLoad(async () => {
    const ags = must(await supabase.from('agreements').select('id, title, status, signed_at, signed_copy, paper_signer, total_fee').eq('project_id', projectId).neq('status', 'void').order('created_at')) as Ag[]
    const ids = ags.filter((a) => a.status === 'signed' && !a.signed_copy).map((a) => a.id)
    const sigs = ids.length ? must(await supabase.from('agreement_signatures').select('agreement_id, signer_name').in('agreement_id', ids)) as { agreement_id: string; signer_name: string }[] : []
    const glance = must(await supabase.from('agreements').select(GLANCE_SELECT).eq('project_id', projectId).eq('status', 'signed').order('signed_at')) as unknown as Glance[]
    // billed so far on each signed agreement's phases (open or paid invoices), to mark payments as billed
    const phs = must(await supabase.from('phases').select('id, code').eq('project_id', projectId)) as { id: string; code: string }[]
    const lines = phs.length ? must(await supabase.from('invoice_lines').select('phase_id, amount, invoices!inner(status)').in('kind', ['phase', 'hourly']).in('phase_id', phs.map((x) => x.id)).in('invoices.status', ['open', 'paid'])) as unknown as { phase_id: string; amount: number }[] : []
    const billed = Object.fromEntries(glance.map((g) => { const codes = new Set(phaseTerms(g).map((x) => x.code)); const ids = new Set(phs.filter((x) => codes.has(x.code)).map((x) => x.id))
      return [g.id, lines.filter((l) => ids.has(l.phase_id)).reduce((a, l) => a + Number(l.amount), 0)] }))
    return { ags, sigs: Object.fromEntries(sigs.map((x) => [x.agreement_id, x.signer_name])), glance, billed }
  }, [projectId])
  const ags = d.data?.ags ?? []
  const open = ags.find((a) => a.status === 'draft' || a.status === 'sent')
  const day = (x: string | null) => (x ? new Date(x).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }) : '')
  const usd = (n: number | null) => (n == null ? '' : '$' + Number(n).toLocaleString('en-US', { maximumFractionDigits: 0 }))
  return (
    <section className="card pad stack">
      <h2>Signed agreement</h2>
      {d.error && <p className="err" role="alert">{d.error}</p>}
      {!d.loading && ags.length === 0 && <p className="muted" style={{ margin: 0 }}>No agreement for this project yet. Write it in <Link to="/proposals">Proposals/Agreements</Link> and link it to this project; then record the signed copy here.</p>}
      {ags.map((a) => <div key={a.id} className="row between" style={{ gap: 10, flexWrap: 'wrap', padding: '8px 0', borderTop: '1px solid #efece6' }}>
        <span><strong>{a.title}</strong> <span className="muted">· {usd(a.total_fee)}</span><br />
          {a.status === 'signed'
            ? <span style={{ color: 'var(--green)', fontSize: 14 }}>Signed {a.signed_copy ? 'on paper' : 'in the portal'} by {a.paper_signer ?? d.data?.sigs[a.id] ?? 'the client'} on {day(a.signed_at)}. Fees and payment schedule are locked.</span>
            : <span className="muted" style={{ fontSize: 14 }}>{a.status === 'sent' ? 'Out for signature in the client portal.' : 'Draft, not signed.'}</span>}</span>
        <span className="row" style={{ gap: 8 }}>
          {a.signed_copy && <SignedCopyLink path={a.signed_copy} className="btn small secondary" />}
          <Link className="btn small secondary" to={`/proposals/${a.id}`}>Open agreement</Link></span>
      </div>)}
      {(d.data?.glance ?? []).map((g) => <details key={g.id} open style={{ borderTop: '1px solid #efece6', paddingTop: 10 }}><summary style={{ cursor: 'pointer', fontWeight: 700 }}>Agreement terms at a glance <span className="muted" style={{ fontWeight: 400, fontSize: 13 }}>· the client sees the same on their project page</span></summary>
        <div style={{ marginTop: 10, overflowX: 'auto' }}><AgreementGlance g={g} billed={d.data?.billed[g.id] ?? 0} /></div></details>)}
      {open && admin && <PaperSignature agreementId={open.id} onDone={() => { d.reload(); onChanged?.() }} />}
    </section>)
}
