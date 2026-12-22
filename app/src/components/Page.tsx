import type { ReactNode } from 'react'

/**
 * Desktop layout standard (styles.css, "Layout standard"): every staff page opens with one PageHeader and puts its
 * content in Cards. The header's title is the sidebar label; the subtitle and the actions are optional.
 */
export function PageHeader({ title, sub, actions, id }: { title: ReactNode; sub?: ReactNode; actions?: ReactNode; id?: string }) {
  return (
    <header className="pg-head">
      <div className="pg-titles">
        <h1 id={id}>{title}</h1>
        {sub && <p className="pg-sub">{sub}</p>}
      </div>
      {actions && <div className="pg-actions">{actions}</div>}
    </header>
  )
}

type CardProps = {
  /** Card title (an h2). Icons and avatars go in meta or actions, never before the title. */
  title?: ReactNode
  /** Muted text right after the title: a count, a status, a date. */
  meta?: ReactNode
  /** Buttons and links on the right of the header row. */
  actions?: ReactNode
  /** Table cards: the body has no padding (rows run edge to edge); the header keeps the standard padding. */
  flush?: boolean
  id?: string
  className?: string
  label?: string
  as?: 'section' | 'div' | 'form'
  onSubmit?: (e: React.FormEvent<HTMLFormElement>) => void
  children?: ReactNode
}

/** One card: header row (title, meta, actions) and a body, with the standard padding and gaps. */
export function Card({ title, meta, actions, flush, id, className, label, as = 'section', onSubmit, children }: CardProps) {
  const hid = id ? id + '-h' : undefined
  const head = (title || actions) && <div className="card-h">
    {title && <h2 id={hid}>{title}</h2>}
    {meta != null && meta !== false && <span className="card-meta">{meta}</span>}
    {actions && <div className="card-act">{actions}</div>}
  </div>
  const props = { id, className: 'card ux-card' + (flush ? ' flush' : '') + (className ? ' ' + className : ''), 'aria-labelledby': title ? hid : undefined, 'aria-label': title ? undefined : label }
  const body = <>{head}{flush ? children : <div className="card-b">{children}</div>}</>
  if (as === 'form') return <form {...props} onSubmit={onSubmit}>{body}</form>
  if (as === 'div') return <div {...props}>{body}</div>
  return <section {...props}>{body}</section>
}
