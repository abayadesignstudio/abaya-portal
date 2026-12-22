import { useState } from 'react'
import { HashRouter, Navigate, Route, Routes } from 'react-router-dom'
import { AuthProvider, useAuth } from './lib/auth'
import SetPassword from './pages/SetPassword'
import Account from './pages/Account'
import SignIn from './pages/SignIn'
import { TwoFactorChallenge, TwoFactorSetup } from './pages/TwoFactor'
import { mfaNeed } from './lib/mfa'
import logoLight from './assets/abaya-logo-light.png'
import StaffLayout from './staff/StaffLayout'
import StaffHome from './staff/Home'
import Projects from './staff/Projects'
import ProjectDetail from './staff/ProjectDetail'
import Time from './staff/Time'
import TimeTotals from './staff/TimeTotals'
import Ask from './staff/Ask'
import Employees from './staff/Employees'
import Invoices from './staff/Invoices'
import InvoiceBuilder from './staff/InvoiceBuilder'
import Proposals from './staff/Proposals'
import AgreementEditor from './staff/AgreementEditor'
import ProposalEditor from './staff/proposal/ProposalEditor'
import ClientUpdates from './staff/ClientUpdates'
import Bills from './staff/Bills'
import Expenses from './staff/Expenses'
import Settings from './staff/Settings'
import SiteEditor from './editor/SiteEditor'
import ClientPortal from './staff/ClientPortal'
import ContactsLibrary from './staff/ContactsLibrary'
import ClientLayout from './client/ClientLayout'
import ClientProject from './client/ClientProject'
import ClientInvoices from './client/ClientInvoices'
import ClientHome from './client/ClientHome'
import ClientAgreement from './client/ClientAgreement'
import ClientFeeChange from './client/ClientFeeChange'

function Gate() {
  const { session, profile, loading, signOut, recovering, endRecovery } = useAuth()
  // two-factor: staff and admins must set it up; anyone who has it is asked for a code on a new sign-in
  const need = mfaNeed(session, profile)
  const [settingUp, setSettingUp] = useState(false) // keeps the setup screen up through its confirmation
  if (need === 'setup' && !settingUp) setSettingUp(true)
  if (!session && settingUp) setSettingUp(false)
  if (loading) return <div role="status" aria-label="Loading" style={{ position: 'fixed', inset: 0, background: '#02253d', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
    <img src={logoLight} alt="Abaya Design & Studio" style={{ width: 200, maxWidth: '60%', opacity: 0.95 }} /></div>
  if (!session) return <SignIn />
  if (recovering) return <SetPassword onDone={endRecovery} />
  if (need === 'challenge') return <TwoFactorChallenge />
  if (need === 'setup' || settingUp) return <TwoFactorSetup done={need === 'none'} onContinue={() => setSettingUp(false)} />
  if (!profile || profile.role === 'none') return (
    <div style={{ maxWidth: 520, margin: '80px auto' }} className="card pad stack">
      <h1>No access yet</h1>
      <p>{session.user.email} hasn’t been invited to the portal. Ask Abaya Design Studio to add this email address.</p>
      <button className="btn secondary" onClick={signOut}>Sign out</button>
    </div>
  )
  if (profile.role === 'client') return (
    <Routes>
      <Route element={<ClientLayout />}>
        <Route index element={<ClientHome />} />
        <Route path="projects/:id" element={<ClientProject />} />
        <Route path="invoices" element={<ClientInvoices />} />
        <Route path="agreements/:id" element={<ClientAgreement />} />
        <Route path="fee-changes/:id" element={<ClientFeeChange />} />
        <Route path="*" element={<Navigate to="/" />} />
      </Route>
    </Routes>
  )
  return (
    <Routes>
      <Route element={<StaffLayout />}>
        <Route index element={<StaffHome />} />
        <Route path="projects" element={<Projects />} />
        <Route path="projects/:id" element={<ProjectDetail />} />
        <Route path="time" element={<Time />} />
        <Route path="time/totals" element={<TimeTotals />} />
        <Route path="ask" element={<Ask />} />
        <Route path="employees" element={<Employees />} />
        <Route path="invoices" element={<Invoices />} />
        <Route path="invoices/new" element={<InvoiceBuilder />} />
        <Route path="invoices/:id" element={<InvoiceBuilder />} />
        <Route path="account" element={<Account />} />
        <Route path="proposals" element={<Proposals />} />
        <Route path="proposals/:id" element={<AgreementEditor />} />
        <Route path="proposals/:id/proposal" element={<ProposalEditor />} />
        <Route path="notifications" element={<ClientUpdates />} />
        <Route path="client-updates" element={<Navigate to="/notifications" />} />
        <Route path="bills" element={<Bills />} />
        <Route path="expenses" element={<Expenses />} />
        <Route path="clients" element={<ContactsLibrary />} />
        <Route path="contacts" element={<Navigate to="/clients" replace />} />
        <Route path="settings" element={<Settings />} />
        <Route path="settings/:section" element={<Settings />} />
        <Route path="site" element={<SiteEditor />} />
        <Route path="client-portal" element={<ClientPortal />} />
        <Route path="*" element={<Navigate to="/" />} />
      </Route>
    </Routes>
  )
}

export default function App() {
  return <AuthProvider><HashRouter><Gate /></HashRouter></AuthProvider>
}
