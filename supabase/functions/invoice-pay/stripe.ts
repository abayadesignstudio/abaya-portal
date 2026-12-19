// Stripe helpers for online invoice payments. Copied next to each function at deploy time (scripts/sync-shared.sh).
// Uses the firm's own Stripe account: STRIPE_SECRET_KEY (a restricted or secret key) and STRIPE_WEBHOOK_SECRET
// (signing secret of the webhook endpoint …/functions/v1/stripe-webhook) live only in Supabase function secrets.
import type { SupabaseClient } from 'npm:@supabase/supabase-js@2'

export const stripeConfigured = () => !!Deno.env.get('STRIPE_SECRET_KEY')
export const stripeMode = () => (Deno.env.get('STRIPE_SECRET_KEY') ?? '').includes('_test_') ? 'test' : 'live'
const round2 = (n: number) => Math.round(n * 100) / 100
// same estimates the invoice builder shows (cards 2.9% + 30¢; ACH 0.8%, $5 cap)
export const cardFee = (t: number) => round2(t * 0.029 + 0.3)
export const achFee = (t: number) => round2(Math.min(t * 0.008, 5))
/** Credit card surcharge when the fee is passed on: Stripe's fee, capped at 3% (Visa's cap). Never kept on debit/prepaid (see stripe-webhook). */
export const cardSurcharge = (t: number) => round2(Math.min(cardFee(t), t * 0.03))
/** Card payment is only offered while the card fee would stay at or under this (invoices up to about $17,231). */
export const CARD_FEE_MAX = 500
export const cardAllowed = (t: number) => cardFee(t) <= CARD_FEE_MAX

/** Flatten { a: { b: 1 } } into Stripe's form encoding a[b]=1. */
function form(o: Record<string, unknown>, pre = '', out = new URLSearchParams()) {
  for (const [k, v] of Object.entries(o)) {
    if (v === undefined || v === null) continue
    const key = pre ? `${pre}[${k}]` : k
    if (typeof v === 'object') form(v as Record<string, unknown>, key, out)
    else out.append(key, String(v))
  }
  return out
}
export async function stripe(method: 'GET' | 'POST', path: string, params?: Record<string, unknown>) {
  const r = await fetch(`https://api.stripe.com/v1${path}${method === 'GET' && params ? `?${form(params)}` : ''}`, {
    method, headers: { Authorization: `Bearer ${Deno.env.get('STRIPE_SECRET_KEY')}`, 'Content-Type': 'application/x-www-form-urlencoded', 'Stripe-Version': '2024-06-20' },
    body: method === 'POST' && params ? form(params) : undefined,
  })
  const data = await r.json().catch(() => ({}))
  if (!r.ok) throw new Error(`Stripe ${r.status}: ${data?.error?.message ?? 'error'}`)
  return data
}

/** Check the Stripe-Signature header (HMAC-SHA256 of "t.payload"); rejects anything older than 5 minutes. */
export async function verifySignature(payload: string, header: string | null) {
  const secret = Deno.env.get('STRIPE_WEBHOOK_SECRET')
  if (!secret || !header) return false
  const t = header.split(',').find((p) => p.startsWith('t='))?.slice(2)
  const sigs = header.split(',').filter((p) => p.startsWith('v1=')).map((p) => p.slice(3))
  if (!t || !sigs.length || Math.abs(Date.now() / 1000 - Number(t)) > 300) return false
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`${t}.${payload}`)))
  const hex = [...mac].map((b) => b.toString(16).padStart(2, '0')).join('')
  return sigs.some((s) => s.length === hex.length && [...s].reduce((d, c, i) => d | (c.charCodeAt(0) ^ hex.charCodeAt(i)), 0) === 0)
}

const money = (n: number) => n.toLocaleString('en-US', { style: 'currency', currency: 'USD' })

/** Tell every admin (bell + home page). */
export async function notifyAdmins(db: SupabaseClient, text: string, href: string) {
  const { data: admins } = await db.from('profiles').select('id').eq('role', 'admin')
  if (admins?.length) await db.from('notifications').insert(admins.map((a) => ({ profile_id: a.id, kind: 'payment', text, href })))
}

// deno-lint-ignore no-explicit-any
type Session = { id: string; metadata?: Record<string, string>; amount_total?: number; payment_method_types?: string[]; customer_details?: { email?: string | null } | any }

/** Apply a successful Checkout payment to its invoice exactly once (Stripe may deliver the same event more than once,
 *  even at the same moment). The database does it in one transaction with the invoice locked: record_stripe_payment. */
export async function recordPayment(db: SupabaseClient, s: Session) {
  const invoiceId = s.metadata?.invoice_id
  const applied = Number(s.metadata?.applied ?? 0)
  if (!invoiceId || !/^[0-9a-f-]{36}$/i.test(invoiceId) || !(applied > 0)) return 'no invoice'
  // what we say was applied can never exceed what Stripe says was charged
  const charged = (s.amount_total ?? 0) / 100
  if (applied > charged + 0.005) {
    await notifyAdmins(db, `Invoice ${s.metadata?.invoice_number ?? ''}: an online payment (${s.id}) was NOT recorded because its amounts don’t agree. Check it in Stripe.`, '#/invoices')
    return 'amount mismatch'
  }
  const fee = round2(charged - applied)
  const { data, error } = await db.rpc('record_stripe_payment', { p_session: s.id, p_invoice: invoiceId, p_applied: applied, p_method: s.metadata?.method === 'ach' ? 'ach' : 'card', p_email: s.customer_details?.email ?? null, p_fee: fee })
  if (error) throw new Error(`record_stripe_payment: ${error.message}`) // a 500 makes Stripe deliver the event again
  const r = data as { result: string; number?: string; full?: boolean; overpaid?: number; how?: string }
  if (r.result !== 'recorded') return r.result
  const by = r.how === 'ACH (Stripe)' ? 'bank transfer' : 'card'
  await notifyAdmins(db, `Invoice ${r.number} ${r.full ? 'paid in full' : 'partly paid'} online: ${money(applied)} by ${by}.`, '#/invoices')
  if ((r.overpaid ?? 0) > 0.004) await notifyAdmins(db, `Invoice ${r.number} was OVERPAID by ${money(r.overpaid!)} online (paid more than once). Refund ${money(r.overpaid!)} in Stripe.`, '#/invoices')
  return 'recorded'
}

/** Note a session as processing / failed / expired. True only the first time, so repeats add no second event. */
export async function markSession(db: SupabaseClient, s: Session, status: 'open' | 'processing' | 'failed' | 'expired') {
  const { data, error } = await db.rpc('mark_stripe_session', { p_session: s.id, p_invoice: s.metadata?.invoice_id, p_method: s.metadata?.method === 'ach' ? 'ach' : 'card', p_applied: Number(s.metadata?.applied ?? 0), p_status: status })
  if (error) throw new Error(`mark_stripe_session: ${error.message}`)
  return data === true
}
