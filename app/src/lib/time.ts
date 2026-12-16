import { toNative } from './native'
import { supabase } from './supabase'
import { must } from './useQuery'
import { sortPhases } from './projectContent'

export const ACTIVITIES = ['Administration', 'Basic Services', 'Change Order', 'Internal Staff Meeting', 'Meeting (office)', 'Meeting (site)', 'Past Hours', 'Renderings', 'Research', 'RFP/RFQ', 'Travel']
export const OVERHEAD = ['Equipment', 'Insurance', 'Meetings', 'Office Admin.', 'Personal Days', 'Rent', 'Sick Leave']
export const ROLES = ['Principal', 'Project Architect', 'Designer']

export type Proj = { id: string; number: string; name: string; sector: string | null; status: string; phases: { id: string; code: string; name?: string | null; parent_phase_id?: string | null; status?: string; start_date?: string | null; end_date?: string | null }[] }
/** Active projects with their phases. Every project also offers the firm's one Overhead phase (code OH; the row lives on the
 *  Overhead project) for time on a project that isn't part of a contract phase. The database marks that time not billable. */
export const loadProjects = async () => {
  const list = (must(await supabase.from('projects').select('id, number, name, sector, status, phases(id, code, sort, name, parent_phase_id, status, start_date, end_date)').in('status', ['active', 'paused']).order('number', { ascending: false })) as unknown as Proj[]).map((p) => ({ ...p, phases: sortPhases(p.phases) }))
  const oh = list.find((p) => p.number === 'OH')?.phases.find((x) => x.code === OH_PHASE)
  return oh ? list.map((p) => (p.number === 'OH' ? p : { ...p, phases: [...p.phases, oh] })) : list
}
export const OH_PHASE = 'OH'

export const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
export const mondayOf = (d: Date) => { const x = new Date(d.getFullYear(), d.getMonth(), d.getDate()); x.setDate(x.getDate() - ((x.getDay() + 6) % 7)); return x }
export const hrs = (min: number) => { const h = Math.round(min / 60 * 100) / 100; return String(h) }

// a timer change anywhere tells the timesheet to refresh
export const TIME_CHANGED = 'abaya:time-changed'
export const announceTimeChange = () => { window.dispatchEvent(new Event(TIME_CHANGED)); toNative({ type: 'timeChanged' }) } // the app's native Time screen reloads too
