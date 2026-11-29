// A k6 load test: guests browsing the demo trip, the site's real traffic.
//
//   k6 run -e BASE_URL=http://localhost:8000 scripts/load/browse.js
//
// setup() starts one demo account (POST /api/auth/guest, as "Try the demo" does) and every
// virtual user reuses its session, so the run counts as one guest, not hundreds: the
// per-address demo limit and the cap on live guests aren't touched. Each iteration is what
// the app's pages fetch: who am I, the timeline, the trips, one trip, a few thumbnails.
//
// The load ramps up in steps so the point where latency degrades shows up as a step in the
// results (and on the dashboard). Results go in docs/performance.md, before and after a fix.
// Only run this against production with docs/monitoring.md's dashboard open, outside busy
// hours: it is real load on a 1 GB server.
import http from 'k6/http'
import { check, group, sleep } from 'k6'

const BASE = __ENV.BASE_URL || 'http://localhost:8000'

export const options = {
  scenarios: {
    browse: {
      executor: 'ramping-vus',
      startVUs: 1,
      stages: [
        { duration: '1m', target: 5 },
        { duration: '2m', target: 5 },
        { duration: '1m', target: 15 },
        { duration: '2m', target: 15 },
        { duration: '1m', target: 30 },
        { duration: '2m', target: 30 },
        { duration: '30s', target: 0 },
      ],
      gracefulRampDown: '10s',
    },
  },
  thresholds: {
    // What "fine" means for this site: most API calls feel instant, and nothing fails.
    'http_req_duration{kind:api}': ['p(95)<500'],
    http_req_failed: ['rate<0.01'],
  },
}

export function setup() {
  const res = http.post(`${BASE}/api/auth/guest`, null, { redirects: 0 })
  check(res, { 'demo started': (r) => r.status === 200 })
  if (res.status !== 200) throw new Error(`Couldn't start a demo account: ${res.status} ${res.body}`)
  const cookies = Object.entries(res.cookies).map(([name, [c]]) => `${name}=${c.value}`).join('; ')
  return { cookies, tripId: res.json('trip_id') }
}

export default function ({ cookies, tripId }) {
  const params = (name) => ({ headers: { Cookie: cookies }, tags: { kind: 'api', name } })
  group('open the app', () => {
    http.get(`${BASE}/api/auth/me`, params('/api/auth/me'))
    const timeline = http.get(`${BASE}/api/timeline`, params('/api/timeline'))
    check(timeline, { 'timeline loads': (r) => r.status === 200 })
    http.get(`${BASE}/api/trips`, params('/api/trips'))
    // A few thumbnails: each is a redirect to a presigned S3 URL. Only the API's redirect
    // is measured; following it would load-test S3.
    const photos = timeline.status === 200 ? timeline.json('trips.0.days.0.photos') || [] : []
    for (const p of photos.slice(0, 6)) {
      http.get(`${BASE}/api/photos/${p.id}/thumb`, { ...params('/api/photos/{id}/thumb'), redirects: 0 })
    }
  })
  sleep(1 + Math.random() * 2) // reading the timeline
  group('open the trip', () => {
    if (tripId) {
      const trip = http.get(`${BASE}/api/trips/${tripId}`, params('/api/trips/{id}'))
      check(trip, { 'trip loads': (r) => r.status === 200 })
    }
  })
  sleep(2 + Math.random() * 3) // looking at the map
}
