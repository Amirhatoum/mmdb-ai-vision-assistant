import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import { App } from './App'
import { describeAge, locationFreshness, tileFor } from './accountApi'

afterEach(() => {
  cleanup()
  sessionStorage.clear()
  vi.restoreAllMocks()
})

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), { status, headers: { 'Content-Type': 'application/json' } })
}

const caregiverId = '22222222-2222-4222-8222-222222222222'
const userId = '33333333-3333-4333-8333-333333333333'

it('signs a caregiver in with a password and shows linked people with live location and SOS', async () => {
  const requests: { path: string; method: string; body?: string }[] = []
  let signedIn = false
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
    const path = String(input)
    requests.push({ path, method: init?.method ?? 'GET', body: init?.body as string | undefined })
    if (path.endsWith('/auth/session')) {
      return signedIn ? json({ authenticated: true, userId: caregiverId, role: 'caregiver' }) : json({ error: 'authentication required' }, 401)
    }
    if (path.endsWith('/auth/login')) {
      signedIn = true
      return json({ authenticated: true, userId: caregiverId, role: 'caregiver' })
    }
    if (path.endsWith('/account/caregiver/users')) {
      return json({
        checkedAt: '2026-11-26T10:00:00Z',
        users: [{
          linkId: 'l1', userId, name: 'Rana', online: true, assistantActive: true,
          shareLocation: true, allowCalls: true, locationAgeSeconds: 30,
          location: { latitude: 33.8938, longitude: 35.5018, accuracyM: 12, recordedAt: '2026-11-26T09:59:30Z' },
          openAlerts: [{ id: 'a1', userId, userName: 'Rana', kind: 'manual', status: 'open', createdAt: '2026-11-26T09:59:00Z', latitude: 33.8938, longitude: 35.5018 }],
        }],
      })
    }
    if (path.includes('/account/sos/a1/acknowledge')) return json({ updated: true })
    return json({ error: 'unexpected' }, 404)
  })

  render(<App />)
  await screen.findByRole('heading', { name: 'Operations console' })
  fireEvent.change(screen.getByLabelText('Email'), { target: { value: 'carer@example.com' } })
  fireEvent.change(screen.getByLabelText('Password'), { target: { value: 'correct horse 1' } })
  fireEvent.click(screen.getByRole('button', { name: 'Sign in' }))

  await screen.findByRole('heading', { name: 'People you support' })
  const login = requests.find((request) => request.path.endsWith('/auth/login'))
  expect(JSON.parse(login?.body ?? '{}')).toMatchObject({ email: 'carer@example.com', client: 'dashboard' })
  expect(await screen.findByText('Rana')).toBeInTheDocument()
  expect(screen.getByText(/Live location/)).toBeInTheDocument()
  expect(screen.getByRole('img', { name: /Map showing Rana/ })).toBeInTheDocument()
  expect(screen.getByText(/needs a response/)).toBeInTheDocument()
  // Caregivers do not get the owner's memory or live-vision pages.
  expect(screen.queryByRole('button', { name: /Memories/ })).toBeNull()
  expect(screen.queryByRole('button', { name: /Live vision/ })).toBeNull()

  fireEvent.click(screen.getByRole('button', { name: "I'm responding" }))
  await waitFor(() => expect(requests.some((request) => request.path.includes('/account/sos/a1/acknowledge') && request.method === 'POST')).toBe(true))
  expect(sessionStorage.getItem('mmdb.dashboard.token')).toBeNull()
})

it('shows the recovery code once after creating an account', async () => {
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
    const path = String(input)
    if (path.endsWith('/auth/session')) return json({ error: 'authentication required' }, 401)
    if (path.endsWith('/auth/signup')) {
      return json({ authenticated: true, userId: caregiverId, role: 'caregiver', recoveryCode: 'ABCD-EFGH-JKLM-NPQR' }, 201)
    }
    if (path.endsWith('/account/caregiver/users')) return json({ users: [], checkedAt: '2026-11-26T10:00:00Z' })
    return json({}, 404)
  })
  render(<App />)
  await screen.findByRole('heading', { name: 'Operations console' })
  fireEvent.click(screen.getByRole('tab', { name: 'Create account' }))
  fireEvent.change(screen.getByLabelText('Email'), { target: { value: 'new@example.com' } })
  fireEvent.change(screen.getByLabelText('Password'), { target: { value: 'correct horse 1' } })
  fireEvent.change(screen.getByLabelText('Repeat password'), { target: { value: 'different' } })
  fireEvent.click(screen.getByRole('button', { name: 'Create account' }))
  expect(await screen.findByText('The two passwords do not match.')).toBeInTheDocument()
  fireEvent.change(screen.getByLabelText('Repeat password'), { target: { value: 'correct horse 1' } })
  fireEvent.click(screen.getByRole('button', { name: 'Create account' }))
  expect(await screen.findByLabelText('Recovery code')).toHaveTextContent('ABCD-EFGH-JKLM-NPQR')
  fireEvent.click(screen.getByRole('button', { name: /I saved it/ }))
  expect(await screen.findByText(/No linked people yet/)).toBeInTheDocument()
})

it('computes map tiles and location freshness', () => {
  const tile = tileFor(0, 0, 1)
  expect(tile.x).toBeCloseTo(1)
  expect(tile.y).toBeCloseTo(1)
  expect(locationFreshness(30)).toBe('live')
  expect(locationFreshness(600)).toBe('recent')
  expect(locationFreshness(7200)).toBe('stale')
  expect(locationFreshness(undefined)).toBe('stale')
  expect(describeAge(90)).toBe('2 min ago')
})

it('shows a caregiver the questions and answers only when memories are shared', async () => {
  const requested: string[] = []
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
    const path = String(input)
    requested.push(path)
    if (path.endsWith('/auth/session')) return json({ authenticated: true, userId: caregiverId, role: 'caregiver' })
    if (path.endsWith('/account/caregiver/users')) {
      return json({
        checkedAt: '2026-12-02T10:00:00Z',
        users: [
          { linkId: 'l1', userId, name: 'Rana', openAlerts: [], permissions: { shareMemories: true } },
          { linkId: 'l2', userId: '44444444-4444-4444-8444-444444444444', name: 'Sami', openAlerts: [], permissions: { sosAlerts: true } },
        ],
      })
    }
    if (path.includes(`/caregiver/users/${userId}/memories`)) return json({ items: [], photosShared: false, locationShared: false })
    if (path.includes(`/caregiver/users/${userId}/conversations`)) {
      return json({ items: [{ id: 'c1', createdAt: '2026-12-02T09:00:00Z', question: 'Where is the mouse?', answer: 'On the table, next to a bottle.', language: 'en', source: 'gemini', usedCloud: true, photoPath: '/api/v1/account/caregiver/users/u/memories/m1/media', photoOffsetSeconds: 6 }] })
    }
    return json({ error: 'unexpected' }, 404)
  })

  render(<App />)
  expect(await screen.findByText('Where is the mouse?')).toBeInTheDocument()
  expect(screen.getByText('On the table, next to a bottle.')).toBeInTheDocument()
  expect(screen.getByText(/Questions and answers of Rana/)).toBeInTheDocument()
  expect(screen.getByRole('img', { name: 'Photo near this question' })).toHaveAttribute('src', '/api/v1/account/caregiver/users/u/memories/m1/media')
  expect(screen.getByText('Photo from 6 s later')).toBeInTheDocument()
  expect(screen.queryByText(/Questions and answers of Sami/)).toBeNull()
  expect(requested.some((path) => path.includes('44444444-4444-4444-8444-444444444444/conversations'))).toBe(false)
})
