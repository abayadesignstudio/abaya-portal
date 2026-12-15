import { useRef, useState } from 'react'
import { supabase } from '../lib/supabase'
import { useLoad, must } from '../lib/useQuery'

type Row = { id: string; name: string; path: string; size_bytes: number }
const BUCKET = 'invoice-files'
export const MAX_TOTAL = 10 * 1024 * 1024 // per invoice: larger emails get rejected by some mail servers
const mb = (n: number) => (n / 1048576 < 0.1 ? `${Math.max(1, Math.round(n / 1024))} KB` : `${(n / 1048576).toFixed(1)} MB`)

/** PDFs attached to an invoice: drop them in (or browse). They go out with the invoice email and are listed on the client's invoice page.
 *  `ensureId` saves the draft first when the invoice has never been saved. */
export default function InvoiceFiles({ invoiceId, locked, ensureId }: { invoiceId: string | null; locked: boolean; ensureId: () => Promise<string | null> }) {
  const list = useLoad(async () => (invoiceId ? must(await supabase.from('invoice_files').select('id, name, path, size_bytes').eq('invoice_id', invoiceId).order('created_at')) as Row[] : []), [invoiceId])
  const [busy, setBusy] = useState(false), [err, setErr] = useState(''), [over, setOver] = useState(false)
  const pick = useRef<HTMLInputElement>(null)
  const rows = list.data ?? []
  const used = rows.reduce((a, r) => a + r.size_bytes, 0)

  const add = async (files: File[]) => {
    setErr('')
    const pdfs = files.filter((f) => f.type === 'application/pdf' || /\.pdf$/i.test(f.name))
    if (!pdfs.length) return setErr('Only PDF files can be attached.')
    if (pdfs.length < files.length) setErr('Only the PDF files were added.')
    if (used + pdfs.reduce((a, f) => a + f.size, 0) > MAX_TOTAL) return setErr(`Attachments are limited to ${mb(MAX_TOTAL)} per invoice (${mb(used)} used).`)
    setBusy(true)
    try {
      const inv = invoiceId ?? await ensureId()
      if (!inv) return
      for (const f of pdfs) {
        const path = `${inv}/${crypto.randomUUID()}.pdf`
        const up = await supabase.storage.from(BUCKET).upload(path, f, { contentType: 'application/pdf' })
        if (up.error) throw new Error(up.error.message)
        const ins = await supabase.from('invoice_files').insert({ invoice_id: inv, name: f.name, path, size_bytes: f.size })
        if (ins.error) { await supabase.storage.from(BUCKET).remove([path]); throw new Error(ins.error.message) }
      }
      list.reload()
    } catch (e) { setErr(e instanceof Error ? e.message : String(e)) } finally { setBusy(false) }
  }
  const remove = async (r: Row) => {
    setBusy(true); setErr('')
    const del = await supabase.from('invoice_files').delete().eq('id', r.id)
    if (del.error) setErr(del.error.message); else { await supabase.storage.from(BUCKET).remove([r.path]); list.reload() }
    setBusy(false)
  }
  const open = async (r: Row) => {
    const { data, error } = await supabase.storage.from(BUCKET).createSignedUrl(r.path, 300)
    if (error || !data) return setErr(error?.message ?? 'Could not open the file.')
    window.open(data.signedUrl, '_blank', 'noopener')
  }

  return (
    <div>
      <span className="l">Attachments (PDF)</span>
      {rows.length > 0 && <ul className="ifl-list">{rows.map((r) => <li key={r.id}>
        <button type="button" className="linkbtn ifl-name" onClick={() => open(r)} title="Open">{r.name}</button>
        <span className="muted num">{mb(r.size_bytes)}</span>
        {!locked && <button type="button" className="ifl-x" disabled={busy} onClick={() => remove(r)} aria-label={`Remove ${r.name}`} title="Remove">
          <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d="M1 1l8 8M9 1L1 9" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></svg></button>}
      </li>)}</ul>}
      {!locked && <>
        <div className={'ifl-drop' + (over ? ' over' : '')} role="button" tabIndex={0} aria-label="Attach PDFs: drop files here or press Enter to browse"
          onClick={() => pick.current?.click()} onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); pick.current?.click() } }}
          onDragOver={(e) => { e.preventDefault(); setOver(true) }} onDragLeave={() => setOver(false)}
          onDrop={(e) => { e.preventDefault(); setOver(false); add([...e.dataTransfer.files]) }}>
          {busy ? 'Uploading…' : <>Drop PDFs here, or <u>browse</u></>}
        </div>
        <input ref={pick} type="file" accept="application/pdf,.pdf" multiple hidden onChange={(e) => { add([...(e.target.files ?? [])]); e.target.value = '' }} />
        <small className="muted">Sent with the invoice email and listed on the client’s invoice page. Up to {mb(MAX_TOTAL)} per invoice.</small>
      </>}
      {locked && rows.length === 0 && <p className="muted" style={{ margin: 0, fontSize: 13 }}>None</p>}
      {err && <p className="err" role="alert" style={{ margin: '4px 0 0' }}>{err}</p>}
    </div>)
}
