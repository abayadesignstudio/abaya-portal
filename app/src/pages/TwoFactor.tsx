import { useEffect, useRef, useState } from 'react'
import logoLight from '../assets/abaya-logo-light.png'
import QrCode from '../components/QrCode'
import { useAuth } from '../lib/auth'
import { authenticators, beginSetup, finishSetup, passedTwoFactor, verifyCode } from '../lib/mfa'
import { supabase } from '../lib/supabase'

const digits = (s: string) => s.replace(/\D/g, '').slice(0, 6)

/** The 6-digit field: number pad on phones, the keyboard's one-time-code suggestion, submits itself at 6 digits. */
function CodeField({ id, value, onChange, onFull, disabled }: { id: string; value: string; onChange: (v: string) => void; onFull: (v: string) => void; disabled?: boolean }) {
  const ref = useRef<HTMLInputElement>(null)
  useEffect(() => { ref.current?.focus() }, [])
  return <input ref={ref} id={id} className="input code-field" inputMode="numeric" pattern="[0-9]*" autoComplete="one-time-code" maxLength={6} placeholder="000000" aria-describedby={`${id}-hint`}
    disabled={disabled} value={value} onChange={(e) => { const v = digits(e.target.value); onChange(v); if (v.length === 6) onFull(v) }} />
}

function Shell({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div style={{ minHeight: '100dvh', display: 'grid', placeContent: 'center', justifyItems: 'center', gap: 28, background: 'var(--navy)', padding: 16 }}>
      <img src={logoLight} alt="Abaya Design Studio" style={{ width: 'min(360px, 80vw)', height: 'auto', display: 'block' }} />
      <div className="card pad stack" style={{ width: 'min(440px, calc(100vw - 32px))' }}>
        <h1 style={{ fontSize: 22, textAlign: 'center' }}>{title}</h1>
        {children}
      </div>
    </div>
  )
}

/** Shown after Google / password / email-link sign-in when the account has an authenticator: ask for its code. */
export function TwoFactorChallenge() {
  const { signOut } = useAuth()
  const [code, setCode] = useState('')
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const check = async (v: string) => {
    if (busy) return
    setBusy(true); setErr('')
    const e = await verifyCode(v)
    if (e) { setErr(e); setCode(''); setBusy(false) } // on success the session changes and the portal opens
  }
  return (
    <Shell title="Enter your code">
      <form className="stack" onSubmit={(e) => { e.preventDefault(); if (code.length === 6) check(code) }}>
        <div><label className="l" htmlFor="tf-code">6-digit code</label>
          <CodeField id="tf-code" value={code} onChange={setCode} onFull={check} disabled={busy} />
          <p id="tf-code-hint" className="muted" style={{ margin: '6px 0 0', fontSize: 13.5 }}>Open your authenticator app and enter the code for Abaya Portal.</p></div>
        <button className="btn" disabled={busy || code.length < 6}>{busy ? 'Checking…' : 'Continue'}</button>
        {err && <p className="err" role="alert">{err}</p>}
        <p className="muted" style={{ margin: 0, fontSize: 13.5, textAlign: 'center' }}>Lost your phone? Ask an Abaya admin to reset your authenticator.</p>
        <button type="button" className="linkbtn" style={{ textDecoration: 'underline', alignSelf: 'center' }} onClick={signOut}>Sign out</button>
      </form>
    </Shell>
  )
}

/** Adding an authenticator: QR code (or the key typed by hand), then one code to prove it works. */
export function AuthenticatorSetup({ onDone, onCancel }: { onDone: () => void; onCancel?: () => void }) {
  const [f, setF] = useState<{ id: string; uri: string; secret: string } | null>(null)
  const [code, setCode] = useState('')
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const [copied, setCopied] = useState(false)
  const started = useRef(false)
  const start = async () => { setErr(''); const r = await beginSetup(); if ('error' in r) setErr(r.error); else setF(r) }
  useEffect(() => { if (!started.current) { started.current = true; start() } }, [])
  const check = async (v: string) => {
    if (busy || !f) return
    setBusy(true); setErr('')
    const e = await finishSetup(f.id, v)
    if (e) { setErr(e); setCode(''); setBusy(false) } else onDone()
  }
  const copy = async () => { if (!f) return; try { await navigator.clipboard.writeText(f.secret); setCopied(true); setTimeout(() => setCopied(false), 2000) } catch { /* shown on screen anyway */ } }
  if (!f) return <div className="stack">{err ? <><p className="err" role="alert">{err}</p><button type="button" className="btn secondary" onClick={start}>Try again</button></> : <p className="muted" role="status" style={{ margin: 0, textAlign: 'center' }}>Preparing…</p>}</div>
  return (
    <form className="stack" onSubmit={(e) => { e.preventDefault(); if (code.length === 6) check(code) }}>
      <ol className="tf-steps">
        <li>Open an authenticator app (the iPhone’s Passwords app, Google Authenticator, 1Password, Authy).</li>
        <li>Scan this code, or on this phone tap <a href={f.uri}>Open in authenticator</a>.
          <div style={{ display: 'grid', justifyItems: 'center', gap: 8, margin: '10px 0 2px' }}>
            <QrCode value={f.uri} size={176} label="QR code to add Abaya Portal to an authenticator app" />
            <div className="muted" style={{ fontSize: 13 }}>Can’t scan? Enter this key by hand:</div>
            <div className="row" style={{ gap: 8, flexWrap: 'wrap', justifyContent: 'center' }}>
              <code className="tf-key">{f.secret.replace(/(.{4})/g, '$1 ').trim()}</code>
              <button type="button" className="btn small secondary" onClick={copy}>{copied ? 'Copied' : 'Copy'}</button>
            </div>
          </div></li>
        <li><label htmlFor="tf-new">Enter the 6-digit code the app shows.</label>
          <div style={{ marginTop: 8 }}><CodeField id="tf-new" value={code} onChange={setCode} onFull={check} disabled={busy} /></div>
          <span id="tf-new-hint" hidden>Six digits from your authenticator app</span></li>
      </ol>
      <button className="btn" disabled={busy || code.length < 6}>{busy ? 'Checking…' : 'Turn on two-factor sign-in'}</button>
      {err && <p className="err" role="alert">{err}</p>}
      {onCancel && <button type="button" className="linkbtn" style={{ textDecoration: 'underline', alignSelf: 'center' }} onClick={onCancel}>Cancel</button>}
    </form>
  )
}

/** Staff and admins must add an authenticator before the portal opens. Ends on a confirmation, then Continue. */
export function TwoFactorSetup({ done, onContinue }: { done: boolean; onContinue: () => void }) {
  const { signOut } = useAuth()
  const [ok, setOk] = useState(false)
  if (done || ok) return (
    <Shell title="Two-factor sign-in is on">
      <div className="ok ux-pulse" role="status" style={{ display: 'flex', gap: 10, alignItems: 'center' }}>
        <svg className="tf-check" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5" /></svg>
        <span>From now on, signing in on a new device asks for a code from your authenticator app.</span>
      </div>
      <button type="button" className="btn" onClick={onContinue}>Continue to the portal</button>
    </Shell>
  )
  return (
    <Shell title="Set up two-factor sign-in">
      <p className="muted" style={{ margin: 0 }}>The portal holds client and financial records, so team accounts need a second step: a code from an authenticator app. It takes about a minute, once.</p>
      <AuthenticatorSetup onDone={() => setOk(true)} />
      <button type="button" className="linkbtn" style={{ textDecoration: 'underline', alignSelf: 'center' }} onClick={signOut}>Sign out</button>
    </Shell>
  )
}

/** My account → Two-factor sign-in: the authenticators on this account, add a backup device, remove one. */
export function TwoFactorSection() {
  const { session, profile } = useAuth()
  const [adding, setAdding] = useState(false)
  const [msg, setMsg] = useState<{ ok: boolean; t: string } | null>(null)
  const [busy, setBusy] = useState(false)
  const list = authenticators(session)
  const required = profile?.role === 'admin' || profile?.role === 'staff'
  const remove = async (id: string) => {
    if (!window.confirm('Remove this authenticator? Codes from it will stop working.')) return
    setBusy(true); setMsg(null)
    const { error } = await supabase.auth.mfa.unenroll({ factorId: id })
    if (!error) await supabase.auth.refreshSession()
    setBusy(false)
    setMsg(error ? { ok: false, t: error.message } : { ok: true, t: 'Authenticator removed.' })
  }
  return (
    <section className="card pad stack" aria-labelledby="tf-h">
      <h2 id="tf-h" style={{ margin: 0 }}>Two-factor sign-in</h2>
      <p className="muted" style={{ margin: 0 }}>{required
        ? 'Signing in on a new device asks for a code from your authenticator app. Team accounts always have this on.'
        : 'Add a code from an authenticator app as a second step when you sign in.'}</p>
      {list.length ? <ul className="tf-list">{list.map((f) => (
        <li key={f.id}><span><span className="badge b-paid">On</span> Authenticator added {new Date(f.created_at).toLocaleDateString([], { month: 'short', day: 'numeric', year: 'numeric' })}</span>
          <button type="button" className="btn small danger" disabled={busy || !passedTwoFactor(session) || (required && list.length < 2)} onClick={() => remove(f.id)}
            title={required && list.length < 2 ? 'Add a second authenticator before removing this one' : undefined}>Remove</button></li>))}</ul>
        : <p style={{ margin: 0 }}><span className="badge">Off</span></p>}
      {msg && <p className={msg.ok ? 'ok' : 'err'} role={msg.ok ? 'status' : 'alert'} style={{ margin: 0 }}>{msg.t}</p>}
      {adding ? <AuthenticatorSetup onCancel={() => setAdding(false)} onDone={() => { setAdding(false); setMsg({ ok: true, t: list.length ? 'Backup authenticator added.' : 'Two-factor sign-in is on.' }) }} />
        : <div className="row" style={{ gap: 8 }}><button type="button" className={list.length ? 'btn secondary' : 'btn'} onClick={() => { setMsg(null); setAdding(true) }}>{list.length ? 'Add a backup authenticator' : 'Turn on two-factor sign-in'}</button></div>}
      {required && list.length === 1 && <p className="muted" style={{ margin: 0, fontSize: 13.5 }}>A second authenticator on another device means a lost phone doesn’t lock you out.</p>}
    </section>
  )
}
