// Which camera the setup panel offers, and which it picks by default.
//
// Distances use the ELP's calibrated focal length, so the default is the ELP at
// 1920x1080 (its fastest mode, and the most pixels across the gauge). It used
// to be "the last option in the list", which on the development laptop was the
// ELP at 1280x720, and would have been the OBS virtual camera whenever OBS ran.
// The backend refuses any camera that is not the ELP anyway; this only makes
// the right choice the one already selected.

/** One option per camera and mode: { key, index, mode, name, elp }. */
export function cameraOptions(cameras) {
  return (cameras || []).flatMap((c) =>
    (c.modes || ['1280x720']).map((m) => ({
      key: `${c.index}:${m}`, index: c.index, mode: m, name: c.name || null, elp: !!c.elp,
    })),
  )
}

/** The key to select: the previous choice if still offered, else the ELP at
 *  1920x1080, else the ELP at any size, else nothing (the user must choose). */
export function defaultCameraKey(options, previous = '') {
  if (previous && options.some((o) => o.key === previous)) return previous
  const elp = options.filter((o) => o.elp)
  return (elp.find((o) => o.mode === '1920x1080') || elp[0] || { key: '' }).key
}

/** What the drop-down shows for an option. */
export function cameraLabel(o) {
  const who = o.elp ? `ELP (${o.name})` : o.name ? `${o.name} — not the ELP` : 'unnamed camera'
  return `Camera ${o.index} — ${who} — ${o.mode}`
}
