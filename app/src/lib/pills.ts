// Sliding selection pills (app UX standard M9): segmented controls, filter chips and the phone tab bar
// share one pill element that slides to the chosen option (250 ms ease-in-out, stretching on the way and
// settling on landing). It animates transform only, retargets from wherever it is if tapped mid-flight,
// and jumps instantly when the person prefers reduced motion. Content still swaps at once (M1).
const HOSTS: [string, string][] = [
  ['.cvp-seg', '[aria-pressed="true"]'],
  ['.ios-seg', '[aria-pressed="true"]'],
  ['.m-chips', '[aria-selected="true"]'],
  ['.disc-chips', '[aria-selected="true"]'],
  ['.mapp-pill', '.on > .ic'],
]
const reduce = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches
type Box = { x: number; y: number; w: number }

function place(host: HTMLElement, sel: string) {
  let pill = host.querySelector(':scope > .slide-pill') as HTMLElement | null
  const t = host.querySelector(sel) as HTMLElement | null
  if (!pill) {
    if (!t) return
    pill = document.createElement('span'); pill.className = 'slide-pill'; pill.setAttribute('aria-hidden', 'true')
    host.prepend(pill); host.classList.add('has-pill')
  }
  if (!t) { pill.style.opacity = '0'; return }
  const h = host.getBoundingClientRect(), r = t.getBoundingClientRect()
  if (!r.width) return
  const box: Box = { x: r.left - h.left + host.scrollLeft - host.clientLeft, y: r.top - h.top + host.scrollTop - host.clientTop, w: r.width }
  const prev = pill.dataset.box ? JSON.parse(pill.dataset.box) as Box : null
  const same = prev && Math.abs(prev.x - box.x) < 0.5 && Math.abs(prev.y - box.y) < 0.5 && Math.abs(prev.w - box.w) < 0.5
  if (same && pill.style.opacity === '1') return
  const running = pill.getAnimations()
  const from = running.length ? getComputedStyle(pill).transform : '' // mid-flight position, so a quick second tap retargets smoothly
  running.forEach((a) => a.cancel())
  pill.style.opacity = '1'
  pill.style.width = `${r.width}px`; pill.style.height = `${r.height}px`
  pill.style.borderRadius = getComputedStyle(t).borderRadius || '999px'
  const end = `translate(${box.x}px, ${box.y}px)`
  pill.style.transform = end
  pill.dataset.box = JSON.stringify(box)
  if (!prev || same || reduce() || Math.abs(prev.y - box.y) > 4) return
  const sx = prev.w / box.w, dist = Math.abs(box.x - prev.x)
  const stretch = 1 + Math.min(0.22, dist / box.w * 0.12)
  const mid = `translate(${(prev.x + box.x) / 2 - (box.w * (stretch - 1)) / 2}px, ${box.y}px) scale(${stretch}, ${2 - stretch > 0.9 ? 2 - stretch : 0.9})`
  const start = from && from !== 'none' ? from : `translate(${prev.x}px, ${prev.y}px) scaleX(${sx})`
  pill.animate([{ transform: start }, { transform: mid, offset: 0.55 }, { transform: end }],
    { duration: 250, easing: 'cubic-bezier(.65,0,.35,1)' })
}

let queued = false
function all() {
  queued = false
  for (const [h, sel] of HOSTS) document.querySelectorAll<HTMLElement>(h).forEach((el) => place(el, sel))
}
const soon = () => { if (!queued) { queued = true; requestAnimationFrame(all) } }

/** Call once at start-up. */
export function startSlidingPills() {
  new MutationObserver(soon).observe(document.body, { subtree: true, childList: true, attributes: true, attributeFilter: ['aria-pressed', 'aria-selected', 'class'] })
  window.addEventListener('resize', soon)
  soon()
}
