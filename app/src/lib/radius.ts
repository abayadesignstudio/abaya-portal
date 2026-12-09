/** Concentric corner radius for an element inside another (app UX standard V1).
 *  R: outer radius, gap: outer border + padding, own: the inner element's own radius.
 *  Small gaps share the centre (never below R/2); past 2R the inner element keeps its own radius.
 *  Used for: segmented tray 9 / pad 2 -> 7; phone card 14 / pad 16 -> chip 7; grouped list 10 / pad 16 -> pill 6. */
export function nestedRadius(R: number, gap: number, own: number): number {
  if (gap <= R) return Math.max(R - gap, R / 2)
  if (gap >= 2 * R) return own
  return R / 2 + (own - R / 2) * ((gap - R) / R)
}
