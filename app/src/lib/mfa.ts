import type { Session } from '@supabase/supabase-js'
import { supabase, type Profile } from './supabase'

/**
 * Two-factor sign-in (a 6-digit code from an authenticator app, on top of Google / password / email link).
 *
 * Staff and admins see client and financial data, so they must have it: 'setup' until they add an authenticator,
 * 'challenge' on every new sign-in after that. Clients may add one; if they have, they're challenged too.
 * A session that has passed the code check carries aal2 in its access token and keeps it across refreshes,
 * so the code is asked once per sign-in on a device, not every visit.
 */
export type MfaNeed = 'none' | 'challenge' | 'setup'

const level = (token: string): string => {
  try { return JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).aal ?? 'aal1' } catch { return 'aal1' }
}
export const passedTwoFactor = (s: Session | null) => !!s && level(s.access_token) === 'aal2'
export const authenticators = (s: Session | null) => (s?.user.factors ?? []).filter((f) => f.factor_type === 'totp' && f.status === 'verified')

export function mfaNeed(session: Session | null, profile: Profile | null): MfaNeed {
  if (!session || !profile) return 'none'
  if (passedTwoFactor(session)) return 'none'
  if (authenticators(session).length) return 'challenge'
  return profile.role === 'admin' || profile.role === 'staff' ? 'setup' : 'none'
}

/** Check a 6-digit code against each of the person's authenticators (they may have a backup device). */
export async function verifyCode(code: string): Promise<string | null> {
  const { data, error } = await supabase.auth.mfa.listFactors()
  if (error) return error.message
  const list = data.totp.filter((f) => f.status === 'verified')
  if (!list.length) { await supabase.auth.refreshSession(); return 'No authenticator is set up on this account any more.' }
  let last = 'That code didn’t match. Codes change every 30 seconds: enter the one showing now.'
  for (const f of list) {
    const r = await supabase.auth.mfa.challengeAndVerify({ factorId: f.id, code })
    if (!r.error) return null
    if (/rate|too many/i.test(r.error.message)) { last = 'Too many tries. Wait a minute, then enter a fresh code.'; break }
  }
  return last
}

/** Start adding an authenticator: clears half-finished attempts, then returns the secret to show as a QR code. */
export async function beginSetup(): Promise<{ id: string; uri: string; secret: string } | { error: string }> {
  const { data: all } = await supabase.auth.mfa.listFactors()
  for (const f of all?.all ?? []) if (f.status === 'unverified') await supabase.auth.mfa.unenroll({ factorId: f.id })
  const { data, error } = await supabase.auth.mfa.enroll({ factorType: 'totp', issuer: 'Abaya Portal', friendlyName: `Authenticator ${new Date().toISOString().slice(0, 16).replace('T', ' ')}` })
  if (error || !data) return { error: error?.message ?? 'Couldn’t start. Try again.' }
  return { id: data.id, uri: data.totp.uri, secret: data.totp.secret }
}

export async function finishSetup(factorId: string, code: string): Promise<string | null> {
  const { error } = await supabase.auth.mfa.challengeAndVerify({ factorId, code })
  if (!error) return null
  return /rate|too many/i.test(error.message) ? 'Too many tries. Wait a minute, then enter a fresh code.' : 'That code didn’t match. Enter the 6 digits your authenticator app shows now.'
}
