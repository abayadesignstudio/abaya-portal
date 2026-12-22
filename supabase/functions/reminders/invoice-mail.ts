// Builds and sends invoice / reminder emails, one per recipient, and logs events.
import type { SupabaseClient } from 'npm:@supabase/supabase-js@2'
import { sendMail, frame, button, paras, esc, money, longDate, FUNCTIONS_URL } from './mail.ts'
import { renderInvoicePdf, loadInvoicePdfData, fetchLogo, toBase64 } from './invoice-pdf.ts'
import { agreementAttachment } from './agreement-pdf.ts'

export async function sendInvoiceEmails(db: SupabaseClient, invoiceId: string, mode: 'invoice' | 'reminder', actor: string | null) {
  const { data: inv, error } = await db.from('invoices')
    .select('id, number, status, total, amount_paid, due_date, issue_date, view_token, email_subject, email_message, reminders_sent, agreement_mode, project_id, projects(number, name), clients(name)')
    .eq('id', invoiceId).maybeSingle()
  if (error) throw new Error(error.message)
  if (!inv) throw new Error('Invoice not found')
  if (inv.status === 'void' || inv.status === 'paid' || inv.status === 'uncollectible') throw new Error(`Invoice is ${inv.status}`)
  const { data: rcpts } = await db.from('invoice_recipients').select('email, kind, track_token').eq('invoice_id', invoiceId)
  if (!rcpts?.length) throw new Error('Add at least one recipient')
  const { data: fs } = await db.from('firm_settings').select('public_base_url').eq('id', 1).maybeSingle()
  const base = (fs?.public_base_url ?? '').replace(/\/$/, '')
  // deno-lint-ignore no-explicit-any
  const project = inv.projects as any, client = inv.clients as any
  const due = Math.max(0, Number(inv.total) - Number(inv.amount_paid))
  const subject = mode === 'reminder'
    ? `Reminder: invoice ${inv.number} — ${money(due)} ${inv.due_date ? `due ${longDate(inv.due_date)}` : 'due'}`
    : (inv.email_subject || `Invoice ${inv.number} — ${project?.name ?? ''}`)
  const intro = mode === 'reminder'
    ? `<p style="margin:0 0 10px">This is a friendly reminder that invoice ${esc(inv.number)} for ${esc(project?.name ?? 'your project')} is still open.</p>`
    : paras(inv.email_message || `Please find our invoice ${inv.number} for ${project?.name ?? 'your project'} below.`)

  const logo = await fetchLogo(base)
  // PDFs attached in the invoice builder go out with the invoice itself (not with reminders), up to 10 MB in all
  const extra: { filename: string; content: string }[] = []
  let agreementFiles = 0
  if (mode === 'invoice') {
    const { data: fl } = await db.from('invoice_files').select('name, path, size_bytes').eq('invoice_id', invoiceId).order('created_at')
    let room = 10 * 1024 * 1024
    for (const f of fl ?? []) {
      if (f.size_bytes > room) { console.error('invoice attachment skipped (over 10 MB in all)', f.name); continue }
      const { data: blob, error: dl } = await db.storage.from('invoice-files').download(f.path)
      if (dl || !blob) { console.error('invoice attachment', f.name, dl?.message); continue }
      extra.push({ filename: /\.pdf$/i.test(f.name) ? f.name : `${f.name}.pdf`, content: toBase64(new Uint8Array(await blob.arrayBuffer())) })
      room -= f.size_bytes
    }
    // "Signed agreement: Attach the PDF to the email": the project's signed agreement(s), or the published one if none is signed yet.
    // With the invoice only, not with reminders. A problem here never stops the email.
    if (inv.agreement_mode === 'attach' && inv.project_id) {
      const { data: ags } = await db.from('agreements').select('id, status').eq('project_id', inv.project_id).in('status', ['sent', 'signed']).order('created_at')
      const signed = (ags ?? []).filter((a) => a.status === 'signed')
      for (const a of signed.length ? signed : (ags ?? [])) {
        try {
          const f = await agreementAttachment(db, a.id)
          if (!f) continue
          if (f.bytes.length > room) { console.error('agreement attachment skipped (over 10 MB in all)', a.id); continue }
          extra.push({ filename: f.filename, content: toBase64(f.bytes) }); agreementFiles++
          room -= f.bytes.length
        } catch (e) { console.error('agreement pdf', a.id, e) }
      }
    }
  }
  const sent: string[] = []
  const failed: { email: string; error: string }[] = []
  for (const r of rcpts) {
    const link = `${base}/invoice/?t=${inv.view_token}&r=${r.track_token}`
    const pixel = `${FUNCTIONS_URL}/track-open?t=${r.track_token}`
    const card = `<div style="margin:18px 0;padding:18px;border:1px solid #e4e0d8;border-radius:8px;text-align:center">
<div style="color:#5f6368">Invoice ${esc(inv.number)} · ${esc(project?.name ?? '')}</div>
<div style="font-size:30px;font-weight:700;margin:6px 0 2px">${money(due)}</div>
<div style="color:#5f6368">${inv.due_date ? `Due ${longDate(inv.due_date)}` : 'Due on receipt'}</div>
${button(link, 'View & pay invoice')}</div>`
    const html = frame(`${intro}${card}<p style="margin:0;font-size:13px;color:#5f6368">The invoice is attached as a PDF${agreementFiles ? `, with the ${agreementFiles > 1 ? 'agreements' : 'agreement'}` : ''}. Questions? Reply to this email.</p>`, pixel)
    const text = `${mode === 'reminder' ? 'Reminder: ' : ''}Invoice ${inv.number} for ${project?.name ?? ''}\nAmount due: ${money(due)}\n${inv.due_date ? `Due ${longDate(inv.due_date)}\n` : ''}View and pay: ${link}\n`
    try {
      // the invoice as a PDF, with this recipient's own link inside (a PDF problem never stops the email)
      let attachments: { filename: string; content: string }[] | undefined
      try { attachments = [{ filename: `Invoice ${inv.number}.pdf`, content: toBase64(await renderInvoicePdf(await loadInvoicePdfData(db, inv.id, link), logo)) }] }
      catch (e) { console.error('invoice pdf', e) }
      const id = await sendMail({ to: r.email, subject, html, text, attachments: [...(attachments ?? []), ...extra] })
      sent.push(r.email)
      await db.from('invoice_events').insert({ invoice_id: inv.id, kind: 'delivered', recipient: r.email, detail: `Accepted by mail service (${id})` })
    } catch (e) {
      failed.push({ email: r.email, error: e instanceof Error ? e.message : String(e) })
      await db.from('invoice_events').insert({ invoice_id: inv.id, kind: 'bounced', recipient: r.email, detail: e instanceof Error ? e.message : String(e) })
    }
  }
  if (sent.length) {
    if (mode === 'invoice') {
      await db.from('invoices').update({ status: 'open', sent_at: new Date().toISOString() }).eq('id', inv.id)
      await db.from('invoice_events').insert({ invoice_id: inv.id, kind: 'sent', actor, detail: `Emailed to ${sent.join(', ')}` })
    } else {
      await db.from('invoices').update({ reminders_sent: (inv.reminders_sent ?? 0) + 1, last_reminder_at: new Date().toISOString() }).eq('id', inv.id)
      await db.from('invoice_events').insert({ invoice_id: inv.id, kind: 'reminder', actor, detail: `Reminder emailed to ${sent.join(', ')}` })
    }
  }
  if (!sent.length) throw new Error(`No email was sent: ${failed.map((f) => `${f.email} (${f.error})`).join('; ')}`)
  return { sent, failed, client: client?.name ?? null }
}
