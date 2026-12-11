import { useEffect, type RefObject } from 'react'

/** Rubber-band a horizontal scroller past its ends (app UX standard M8): pushing beyond the first or last item moves
 *  the content about half the travel with rising resistance, then a spring (stiffness 300, damping 30) brings it back.
 *  Wheel/trackpad everywhere; touch where the system doesn't already bounce (iOS does). New input interrupts the spring.
 *  Moves the scroller's children with transform only; does nothing when the person prefers reduced motion. */
export function useRubberBand(ref: RefObject<HTMLElement | null>, live = true) {
  useEffect(() => {
    const el = ref.current
    if (!el || !live || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return
    const ios = typeof CSS !== 'undefined' && CSS.supports('-webkit-touch-callout', 'none')
    let x = 0, v = 0, raf = 0, idle: ReturnType<typeof setTimeout> | undefined, last = 0, touchX: number | null = null
    const paint = () => { for (const c of el.children) (c as HTMLElement).style.transform = x ? `translateX(${x.toFixed(2)}px)` : '' }
    const spring = () => {
      cancelAnimationFrame(raf); last = performance.now()
      const step = (t: number) => {
        const dt = Math.min(0.032, (t - last) / 1000); last = t
        v += (-300 * x - 30 * v) * dt; x += v * dt
        if (Math.abs(x) < 0.3 && Math.abs(v) < 8) { x = 0; v = 0; paint(); return }
        paint(); raf = requestAnimationFrame(step)
      }
      raf = requestAnimationFrame(step)
    }
    const atStart = () => el.scrollLeft <= 0, atEnd = () => el.scrollLeft + el.clientWidth >= el.scrollWidth - 1
    /** d > 0 = pushing toward the end. Returns true when the push went into the band. */
    const push = (d: number) => {
      if (el.scrollWidth <= el.clientWidth + 1) return false
      if (!x && !((d < 0 && atStart()) || (d > 0 && atEnd()))) return false
      cancelAnimationFrame(raf); v = 0
      const max = Math.min(120, el.clientWidth * 0.3)
      x = Math.max(-max, Math.min(max, x - d * 0.5 * (1 - Math.abs(x) / max))) // half the travel, less the further out
      paint(); return true
    }
    const wheel = (e: WheelEvent) => {
      const d = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.shiftKey ? e.deltaY : 0
      if (!d || !push(d)) return
      e.preventDefault(); clearTimeout(idle); idle = setTimeout(spring, 90)
    }
    const start = (e: TouchEvent) => { touchX = e.touches[0].clientX; cancelAnimationFrame(raf) }
    const move = (e: TouchEvent) => { if (touchX == null) return; const nx = e.touches[0].clientX; push(touchX - nx); touchX = nx }
    const end = () => { touchX = null; if (x) spring() }
    el.addEventListener('wheel', wheel, { passive: false })
    if (!ios) { el.addEventListener('touchstart', start, { passive: true }); el.addEventListener('touchmove', move, { passive: true }); el.addEventListener('touchend', end); el.addEventListener('touchcancel', end) }
    return () => {
      cancelAnimationFrame(raf); clearTimeout(idle); x = 0; paint()
      el.removeEventListener('wheel', wheel); el.removeEventListener('touchstart', start); el.removeEventListener('touchmove', move); el.removeEventListener('touchend', end); el.removeEventListener('touchcancel', end)
    }
  }, [ref, live])
}
