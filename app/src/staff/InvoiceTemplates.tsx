import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { useLoad, must } from '../lib/useQuery'
import { DEFAULT_TPL, tplOf, type Template, type TplOpts } from '../lib/invoiceTemplate'

/** Settings → Invoice templates: named sets of what an invoice shows. The default one is picked for new invoices. */
export default function InvoiceTemplates() {
  const list = useLoad(async () => must(await supabase.from('invoice_templates').select('id, name, options, is_default').order('created_at')) as Template[])
  const [sel, setSel] = useState<string>('')
  const [name, setName] = useState('')
  const [o, setO] = useState<TplOpts>(DEFAULT_TPL)
  const [msg, setMsg] = useState('')
  const [busy, setBusy] = useState(false)
  const cur = (list.data ?? []).find((t) => t.id === sel)
  useEffect(() => { if (!sel && list.data?.length) setSel((list.data.find((t) => t.is_default) ?? list.data[0]).id) }, [list.data, sel])
  useEffect(() => { if (cur) { setName(cur.name); setO(tplOf(cur.options)); setMsg('') } }, [cur?.id]) // eslint-disable-line react-hooks/exhaustive-deps
  const set = (p: Partial<TplOpts>) => setO((x) => ({ ...x, ...p }))
  const save = async () => {
    if (!cur) return
    setBusy(true); setMsg('')
    const { error } = await supabase.from('invoice_templates').update({ name: name.trim() || 'Untitled', options: o, updated_at: new Date().toISOString() }).eq('id', cur.id)
    setBusy(false); setMsg(error ? error.message : 'Saved. New invoices using this template pick it up; invoices already made keep their own copy.')
    list.reload()
  }
  const add = async (copy: boolean) => {
    const { data, error } = await supabase.from('invoice_templates').insert({ name: copy && cur ? `${cur.name} copy` : 'New template', options: copy ? o : DEFAULT_TPL }).select('id').single()
    if (error) return setMsg(error.message)
    await list.reload(); setSel((data as { id: string }).id)
  }
  const makeDefault = async () => {
    if (!cur) return
    await supabase.from('invoice_templates').update({ is_default: false }).eq('is_default', true)
    const { error } = await supabase.from('invoice_templates').update({ is_default: true }).eq('id', cur.id)
    setMsg(error ? error.message : `${cur.name} is now the default for new invoices.`); list.reload()
  }
  const remove = async () => {
    if (!cur || cur.is_default) return
    if (!window.confirm(`Delete the template “${cur.name}”? Invoices made with it keep their layout.`)) return
    const { error } = await supabase.from('invoice_templates').delete().eq('id', cur.id)
    if (error) return setMsg(error.message)
    setSel(''); list.reload()
  }
  const chk = (label: string, v: boolean, on: (v: boolean) => void, hint?: string) =>
    <label className="tog"><input type="checkbox" checked={v} onChange={(e) => on(e.target.checked)} /><span>{label}{hint && <small>{hint}</small>}</span></label>
  const seg = <T extends string>(label: string, v: T, opts: [T, string][], on: (v: T) => void) => <div><span className="l">{label}</span>
    <div className="cvp-seg tpl-seg" role="radiogroup" aria-label={label}>{opts.map(([k, l]) => <button key={k} type="button" role="radio" aria-checked={v === k} aria-pressed={v === k} onClick={() => on(k)}>{l}</button>)}</div></div>

  return (
    <section className="card pad stack" aria-labelledby="it-h">
      <h2 id="it-h" style={{ margin: 0 }}>Invoice templates</h2>
      <p className="muted" style={{ margin: 0, fontSize: 13 }}>Choose what an invoice shows. Pick a template when you build an invoice; the default is used for new ones.</p>
      {list.error && <p className="err">{list.error}</p>}
      <div className="row" style={{ gap: 8, flexWrap: 'wrap' }}>
        <select className="input" style={{ width: 'auto', minWidth: 200 }} value={sel} onChange={(e) => setSel(e.target.value)} aria-label="Template">
          {(list.data ?? []).map((t) => <option key={t.id} value={t.id}>{t.name}{t.is_default ? ' (default)' : ''}</option>)}</select>
        <button type="button" className="btn small secondary" onClick={() => add(false)}>+ New</button>
        <button type="button" className="btn small secondary" onClick={() => add(true)} disabled={!cur}>Duplicate</button>
        {cur && !cur.is_default && <button type="button" className="btn small secondary" onClick={makeDefault}>Make default</button>}
        {cur && !cur.is_default && <button type="button" className="linkbtn" style={{ color: 'var(--red)' }} onClick={remove}>Delete</button>}
      </div>
      {cur && <div className="stack" style={{ gap: 12 }}>
        <div className="row" style={{ gap: 12, flexWrap: 'wrap' }}>
          <label style={{ flex: '1 1 200px' }}><span className="l">Template name</span><input className="input" value={name} onChange={(e) => setName(e.target.value)} /></label>
          <label style={{ flex: '1 1 200px' }}><span className="l">Title on the invoice</span><input className="input" value={o.title} onChange={(e) => set({ title: e.target.value })} placeholder="Invoice" /></label>
        </div>
        <div><span className="l">Phase table columns</span>
          <div className="row" style={{ gap: 16, flexWrap: 'wrap' }}>
            {chk('Fee', o.cols.fee, (v) => set({ cols: { ...o.cols, fee: v } }))}
            {chk('Billed before', o.cols.prev, (v) => set({ cols: { ...o.cols, prev: v } }))}
            {chk('% complete / billed', o.cols.pct, (v) => set({ cols: { ...o.cols, pct: v } }))}
          </div></div>
        {chk('Services table for other items', o.services, (v) => set({ services: v }), 'Other items print under “Services” with description, quantity, rate and current due, then Subtotal and Invoice total. The phase table is left off when no phase is billed.')}
        {seg('Hourly services', o.hours, [['detail', 'Who × hours × rate'], ['summary', 'One line per phase']], (v) => set({ hours: v }))}
        {seg('Reimbursable expenses', o.expenses, [['itemized', 'Each expense'], ['total', 'One total']], (v) => set({ expenses: v }))}
        <div className="stack" style={{ gap: 6 }}>
          <span className="l">Show</span>
          {chk('Service period or payment terms', o.period, (v) => set({ period: v }), '“Services through …”, or the agreement payment’s terms')}
          {chk('Project address', o.address, (v) => set({ address: v }))}
          {chk('Account summary with prior unpaid balance', o.account, (v) => set({ account: v }), 'Default for new invoices; you can still turn it off per invoice')}
          {chk('Signed agreement line', o.footAgreement, (v) => set({ footAgreement: v }))}
          {chk('Drawings released on payment line', o.footDrawings, (v) => set({ footDrawings: v }), 'Default for new invoices')}
          {chk('Late charge terms', o.footLate, (v) => set({ footLate: v }), 'Balances unpaid after the due date accrue the late rate in Firm settings')}
        </div>
        <label><span className="l">Default note printed on the invoice (optional)</span><textarea className="input" rows={2} value={o.note} onChange={(e) => set({ note: e.target.value })} /></label>
        <div className="row" style={{ gap: 10 }}><button type="button" className="btn" disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Save template'}</button>
          {msg && <span role="status" style={{ fontSize: 13 }}>{msg}</span>}</div>
      </div>}
    </section>)
}
