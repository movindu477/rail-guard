import { publishBanner } from '../publishState.js'

// Says loudly when this laptop's camera hazards cannot reach other trains.
export default function PublishBanner(props) {
  const text = publishBanner(props)
  if (!text) return null
  return (
    <div className="publish-banner mono" role="alert">
      {text}
    </div>
  )
}
