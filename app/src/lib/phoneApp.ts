import { createContext, useContext } from 'react'

/** True for pages the phone app shows in its own detail view (mobile/MobileApp.tsx); they keep their phone layout. */
export const InPhoneApp = createContext(false)
export const useInPhoneApp = () => useContext(InPhoneApp)
