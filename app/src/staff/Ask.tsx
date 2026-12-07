import { Fragment, useEffect, useRef, useState, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import './ask.css'

/** Ask Claude about the portal's data. Answers come from the `ask` function, which reads with your own access (read-only). */
type Msg = { role: 'user' | 'assistant'; content: string; error?: boolean }
const KEEP = 'abaya.ask'
const SUGGEST = ['How many hours have I logged on Vaquero?', 'Which invoices are unpaid, and how much is outstanding?', 'What’s left to bill on 2610A?', 'What’s due this week?', 'Hours by project this month']

export default function Ask() {
  return <div className="ask-page"><h1>Ask Claude</h1><AskChat /></div>
}

/** The chat itself: used by the floating Ask button (web), the phone sheet, and the /ask page. The conversation is kept for this browser session. */
export function AskChat({ onNav }: { onNav?: () => void }) {
  const [msgs, setMsgs] = useState<Msg[]>(() => { try { return JSON.parse(sessionStorage.getItem(KEEP) || '[]') } catch { return [] } })
  const [text, setText] = useState('')
  const [busy, setBusy] = useState(false)
  const end = useRef<HTMLDivElement>(null)
  const box = useRef<HTMLTextAreaElement>(null)
  useEffect(() => { box.current?.focus({ preventScroll: true }) }, [])
  useEffect(() => { try { sessionStorage.setItem(KEEP, JSON.stringify(msgs.slice(-30))) } catch { /* private mode */ } end.current?.scrollIntoView({ behavior: 'smooth', block: 'end' }) }, [msgs, busy])

  const send = async (q: string) => {
    q = q.trim(); if (!q || busy) return
    const next = [...msgs, { role: 'user' as const, content: q }]
    setMsgs(next); setText(''); setBusy(true)
    const { data, error } = await supabase.functions.invoke('ask', { body: { messages: next.filter((m) => !m.error).map(({ role, content }) => ({ role, content })) } })
    if (error) {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const body = await (error as any).context?.json?.().catch(() => null)
      setMsgs((m) => [...m, { role: 'assistant', content: body?.error ?? error.message, error: true }])
    } else setMsgs((m) => [...m, { role: 'assistant', content: (data as { answer?: string } | null)?.answer ?? 'No answer.' }])
    setBusy(false)
  }

  return (
    <div className="ask" onClick={(e) => { if (onNav && (e.target as HTMLElement).closest('a[href^="#/"]')) onNav() }}>
      <div className="ask-log" aria-live="polite">
        {msgs.length === 0 && <div className="ask-intro">
          <p className="muted">Ask about projects, hours, fees, invoices, expenses, agreements, tasks and the calendar. Claude reads the portal with your access and can’t change anything.</p>
          <div className="ask-sugg">{SUGGEST.map((q) => <button key={q} type="button" onClick={() => send(q)}>{q}</button>)}</div>
        </div>}
        {msgs.map((m, i) => <div key={i} className={'ask-msg ' + m.role + (m.error ? ' err' : '')}>{m.role === 'assistant' ? <Md text={m.content} /> : m.content}</div>)}
        {busy && <div className="ask-msg assistant ask-wait" aria-label="Claude is looking it up"><span /><span /><span /></div>}
        <div ref={end} />
      </div>
      <form className="ask-bar" onSubmit={(e) => { e.preventDefault(); send(text) }}>
        {msgs.length > 0 && <button type="button" className="ask-new" onClick={() => setMsgs([])} aria-label="New chat" title="New chat">↺</button>}
        <label className="sr" htmlFor="ask-q">Question</label>
        <textarea ref={box} id="ask-q" className="input" rows={1} value={text} placeholder="Ask about your projects…" onChange={(e) => setText(e.target.value)}
          onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); send(text) } }} />
        <button type="submit" className="ask-go" disabled={busy || !text.trim()} aria-label="Ask">↑</button>
      </form>
    </div>
  )
}

/** Web: a round Ask button in the bottom-right corner of every page, opening the chat in a floating panel. */
export function AskLauncher() {
  const [open, setOpen] = useState(false)
  useEffect(() => { if (!open) return; const k = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false) }; window.addEventListener('keydown', k); return () => window.removeEventListener('keydown', k) }, [open])
  return <>
    {open && <div className="ask-pop" role="dialog" aria-label="Ask Claude">
      <div className="ask-pop-head"><strong>Ask Claude</strong><button type="button" className="ask-x" onClick={() => setOpen(false)} aria-label="Close">×</button></div>
      <AskChat />
    </div>}
    <button type="button" className={'ask-fab' + (open ? ' on' : '')} onClick={() => setOpen(!open)} aria-expanded={open} aria-label={open ? 'Close Ask Claude' : 'Ask Claude'} title="Ask Claude"><AskIcon /></button>
  </>
}
export const AskIcon = ({ size = 24 }: { size?: number }) => <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
  <path d="M4.5 6.5a2 2 0 0 1 2-2h11a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H10l-4 3.5V16.5H6.5a2 2 0 0 1-2-2z" /><path d="M12 7.6l.8 1.8 1.8.8-1.8.8-.8 1.8-.8-1.8-1.8-.8 1.8-.8z" /></svg>

/** Small markdown: paragraphs, - / 1. lists, **bold**, `code`, and [text](#/path) or https links. */
function Md({ text }: { text: string }) {
  const blocks = text.split(/\n{2,}/)
  return <>{blocks.map((b, i) => {
    const lines = b.split('\n')
    if (lines.every((l) => /^\s*([-*•]|\d+\.)\s+/.test(l))) {
      const ordered = /^\s*\d+\./.test(lines[0])
      const items = lines.map((l, k) => <li key={k}>{inline(l.replace(/^\s*([-*•]|\d+\.)\s+/, ''))}</li>)
      return ordered ? <ol key={i}>{items}</ol> : <ul key={i}>{items}</ul>
    }
    return <p key={i}>{lines.map((l, k) => <Fragment key={k}>{k > 0 && <br />}{inline(l.replace(/^#+\s*/, ''))}</Fragment>)}</p>
  })}</>
}
function inline(s: string): ReactNode[] {
  const out: ReactNode[] = []
  const re = /\*\*([^*]+)\*\*|`([^`]+)`|\[([^\]]+)\]\(([^)\s]+)\)/g
  let last = 0, m: RegExpExecArray | null, k = 0
  while ((m = re.exec(s))) {
    if (m.index > last) out.push(s.slice(last, m.index))
    if (m[1]) out.push(<strong key={k++}>{m[1]}</strong>)
    else if (m[2]) out.push(<code key={k++}>{m[2]}</code>)
    else if (m[4].startsWith('#/')) out.push(<Link key={k++} to={m[4].slice(1)}>{m[3]}</Link>)
    else if (/^https:\/\//.test(m[4])) out.push(<a key={k++} href={m[4]} target="_blank" rel="noreferrer">{m[3]}</a>)
    else out.push(m[3])
    last = m.index + m[0].length
  }
  if (last < s.length) out.push(s.slice(last))
  return out
}
