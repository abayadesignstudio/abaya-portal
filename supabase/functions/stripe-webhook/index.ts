// Stripe tells the portal when an online payment finishes. Endpoint: …/functions/v1/stripe-webhook
// Events: checkout.session.completed, checkout.session.async_payment_succeeded, checkout.session.async_payment_failed.
//  - Card payments are paid at checkout → recorded on the invoice right away.
//  - Bank (ACH) payments take a few business days: logged as started, recorded when Stripe confirms, or marked failed.
// verify_jwt is off: every request must carry a valid Stripe-Signature for STRIPE_WEBHOOK_SECRET.
import { admin, json } from './mail.ts'
import { verifySignature, recordPayment, markSession, notifyAdmins, stripe } from './stripe.ts'

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'POST only' }, 405)
  const payload = await req.text()
  if (!(await verifySignature(payload, req.headers.get('stripe-signature')))) return json({ error: 'Bad signature' }, 400)
  const ev = JSON.parse(payload)
  const s = ev.data?.object
  if (!s?.metadata?.invoice_id || !/^[0-9a-f-]{36}$/i.test(s.metadata.invoice_id)) return json({ ignored: true })
  const db = admin()
  const num = s.metadata.invoice_number ?? ''
  if (ev.type === 'checkout.session.completed') {
    if (s.payment_status === 'paid') {
      const result = await recordPayment(db, s)
      if (result === 'recorded') await refundDebitSurcharge(db, s) // only the first delivery: never refund the surcharge twice
      return json({ result })
    }
    // ACH: money is on its way (a repeated delivery changes nothing and says nothing)
    if (!(await markSession(db, s, 'processing'))) return json({ result: 'already noted' })
    await db.from('invoice_events').insert({ invoice_id: s.metadata.invoice_id, kind: 'payment_started', recipient: s.customer_details?.email ?? null,
      detail: `Bank transfer of $${s.metadata.applied} submitted; it usually clears in about 4 business days. Stripe ref ${s.id}` })
    await notifyAdmins(db, `Invoice ${num}: bank transfer of $${s.metadata.applied} submitted (clears in about 4 business days).`, '#/invoices')
    return json({ result: 'processing' })
  }
  if (ev.type === 'checkout.session.async_payment_succeeded') return json({ result: await recordPayment(db, s) })
  if (ev.type === 'checkout.session.async_payment_failed') {
    if (!(await markSession(db, s, 'failed'))) return json({ result: 'already noted' })
    await db.from('invoice_events').insert({ invoice_id: s.metadata.invoice_id, kind: 'payment_failed', detail: `Bank transfer of $${s.metadata.applied} failed. Stripe ref ${s.id}` })
    await notifyAdmins(db, `Invoice ${num}: bank transfer of $${s.metadata.applied} failed.`, '#/invoices')
    return json({ result: 'failed' })
  }
  return json({ ignored: ev.type })
})

/** A credit card surcharge must never stay on a debit or prepaid card (card network rules; Tex. Bus. & Com. Code §604A.002).
 *  Checkout can't tell the card type in advance, so when the card turns out not to be credit, refund the surcharge now. */
// deno-lint-ignore no-explicit-any
async function refundDebitSurcharge(db: any, s: any) {
  const fee = Number(s.metadata?.surcharge ?? 0)
  if (!(fee > 0) || !s.payment_intent) return
  try {
    const pi = await stripe('GET', `/payment_intents/${s.payment_intent}`, { expand: { 0: 'latest_charge' } })
    const funding = pi?.latest_charge?.payment_method_details?.card?.funding
    if (funding === 'credit') return
    await stripe('POST', '/refunds', { payment_intent: s.payment_intent, amount: Math.round(fee * 100), reason: 'requested_by_customer', metadata: { why: `surcharge on ${funding ?? 'unknown'} card` } })
    await db.from('invoice_events').insert({ invoice_id: s.metadata.invoice_id, kind: 'note', detail: `Paid with a ${funding ?? 'non-credit'} card: the $${fee.toFixed(2)} credit card surcharge was refunded automatically.` })
  } catch (e) {
    console.error(e)
    await notifyAdmins(db, `Invoice ${s.metadata?.invoice_number ?? ''}: check whether the $${fee.toFixed(2)} card surcharge needs refunding (debit/prepaid card check failed).`, '#/invoices')
  }
}
