import { fmtDist, haversineM } from '../firebase.js'
import { ageLabel, freshness } from '../trainAge.js'

const TAG_CLASS = { LIVE: 'val-ok', STALE: 'val-warn', DROPPED: 'val-danger' }

export default function TrainList({ trains, ownUnitId, ownPos, nowMs }) {
  const sorted = [...trains].sort((a, b) => (b.tsMs || 0) - (a.tsMs || 0))
  return (
    <section className="panel fleet-panel">
      <div className="panel-head">
        <span className="section-label">LIVE TRAINS</span>
        <span className="count-tag mono">{sorted.length}</span>
      </div>
      <div className="list-scroll">
        {!sorted.length ? (
          <div className="empty-row">No units reporting.</div>
        ) : (
          sorted.map((t) => {
            const tag = freshness(t.tsMs, t.fixAgeMs, nowMs)
            const cls = TAG_CLASS[tag]
            const isOwn = ownUnitId && t.unitId === ownUnitId
            const dist = !isOwn && ownPos ? fmtDist(haversineM(ownPos.lat, ownPos.lon, t.lat, t.lon)) : null
            return (
              <div className={`item-row ${tag === 'DROPPED' ? 'row-dropped' : ''}`} key={t.id}>
                <div className="item-main">
                  <span className="item-title mono">{t.trainNo || t.unitId}</span>
                  <span className="item-sub">{t.service}{isOwn ? ' · THIS UNIT' : ''}</span>
                </div>
                <div className="item-meta mono">
                  {dist && <span>{dist} · </span>}
                  <span>{ageLabel(t.tsMs, t.fixAgeMs, nowMs)} · </span>
                  <span className={cls}>{tag}</span>
                </div>
              </div>
            )
          })
        )}
      </div>
    </section>
  )
}
