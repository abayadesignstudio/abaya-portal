import { PHASE_NAME } from '../lib/supabase'
import { payments, phaseTerms, excluded, type Glance } from '../lib/agreementGlance'

const usd = (n: number) => '$' + n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const day = (x: string | null) => (x ? new Date(x).toLocaleDateString('en-US', { month: 'long', day: 'numeric', year: 'numeric' }) : '')

/** The signed agreement at a glance — the same view for staff (Contract tab) and the client (Contract panel).
 *  billed: total billed so far on this agreement's phases, to mark payments as billed. */
export default function AgreementGlance({ g, billed }: { g: Glance; billed?: number }) {
  const pay = payments(g), terms = phaseTerms(g), ex = excluded(g)
  return (
    <div className="glance stack" style={{ gap: 14 }}>
      <p className="muted" style={{ margin: 0, fontSize: 14 }}>From <strong>{g.title}</strong>{g.signed_at ? `, signed ${day(g.signed_at)}` : ''}. Fee <strong>{usd(Number(g.total_fee) || 0)}</strong>.</p>
      {pay.length > 0 && <div>
        <h3 style={{ margin: '0 0 6px', fontSize: 15 }}>Payment schedule</h3>
        <table className="table glance-t"><thead><tr><th>Payment</th><th>When</th><th className="r">Amount</th>{billed != null && <th>Status</th>}</tr></thead><tbody>
          {pay.map((p) => <tr key={p.i}><td><strong>{p.label}</strong>{p.phaseText && <div className="muted" style={{ fontSize: 13 }}>{p.phaseText}</div>}</td>
            <td style={{ fontSize: 14 }}>{p.due}</td><td className="r num">{usd(p.amount)}<div className="muted" style={{ fontSize: 12 }}>{p.pct}%</div></td>
            {billed != null && <td>{billed >= p.through - 0.5 ? <span style={{ color: 'var(--green)', fontWeight: 700 }}>Billed</span> : billed > p.through - p.amount + 0.5 ? <span style={{ color: '#b54708', fontWeight: 700 }}>Partly billed</span> : <span className="muted">Not billed</span>}</td>}</tr>)}
        </tbody></table></div>}
      {terms.length > 0 && <div>
        <h3 style={{ margin: '0 0 6px', fontSize: 15 }}>Included by phase</h3>
        <table className="table glance-t"><thead><tr><th>Phase</th><th className="r">Meetings</th><th className="r">Revision rounds</th><th>Deliverables</th></tr></thead><tbody>
          {terms.map((t) => <tr key={t.code}><td><strong>{t.code}</strong> <span className="muted">{PHASE_NAME[t.code]}</span></td>
            <td className="r num">{t.meet}</td><td className="r num">{t.rev}</td>
            <td style={{ fontSize: 14 }}>{t.deliv.length ? <ul style={{ margin: 0, paddingLeft: 18 }}>{t.deliv.map((d) => <li key={d}>{d}</li>)}</ul> : <span className="muted">—</span>}</td></tr>)}
        </tbody></table></div>}
      {ex.length > 0 && <div>
        <h3 style={{ margin: '0 0 6px', fontSize: 15 }}>Not included</h3>
        <ul style={{ margin: 0, paddingLeft: 18, fontSize: 14 }}>{ex.map((x) => <li key={x}>{x}</li>)}</ul></div>}
    </div>)
}
