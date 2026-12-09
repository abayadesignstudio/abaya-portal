import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './styles.css'
import App from './App'
import { startSlidingPills } from './lib/pills'

createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>)
startSlidingPills()
