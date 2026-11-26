import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import { CaregiverPeople, LinkPerson, describePermissions } from './Accounts'
import { noPermissions } from './accountApi'

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), { status, headers: { 'Content-Type': 'application/json' } })
}

it('creates, shows and cancels a caregiver code for the reverse linking flow', async () => {
  const calls: string[] = []
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
    const key = `${init?.method ?? 'GET'} ${String(input)}`
    calls.push(key)
    if (key === 'GET /api/v1/account/links/caregiver-code') return json({ active: false })
    if (key === 'POST /api/v1/account/links/caregiver-code') return json({ code: 'WXYZ-2345', expiresAt: '2026-11-26T10:30:00Z' }, 201)
    if (key === 'DELETE /api/v1/account/links/caregiver-code') return json({ active: false })
    return json({ error: 'unexpected' }, 404)
  })

  render(<LinkPerson />)
  expect(screen.getByRole('heading', { name: 'Link a person' })).toBeInTheDocument()
  fireEvent.click(screen.getByRole('button', { name: 'Create my code' }))
  const code = await screen.findByText('WXYZ-2345')
  expect(code).toHaveAttribute('aria-label', 'W X Y Z 2 3 4 5')
  fireEvent.click(screen.getByRole('button', { name: 'Cancel code' }))
  await waitFor(() => expect(screen.queryByText('WXYZ-2345')).not.toBeInTheDocument())
  expect(calls).toContain('DELETE /api/v1/account/links/caregiver-code')
})

it('shows only what the person shared: no activity, approximate location, no memories', async () => {
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
    if (String(input).endsWith('/account/caregiver/users')) {
      return json({
        checkedAt: '2026-11-26T10:00:00Z',
        users: [{
          linkId: 'l1', userId: '33333333-3333-4333-8333-333333333333', name: 'Rana', email: 'rana@example.com',
          permissions: { ...noPermissions, sosAlerts: true, shareLocation: true },
          shareLocation: true, allowCalls: false, locationAgeSeconds: 300,
          location: { latitude: 33.89, longitude: 35.5, accuracyM: 1000, recordedAt: '2026-11-26T09:55:00Z' },
          openAlerts: [],
        }],
      })
    }
    return json({ error: 'unexpected' }, 404)
  })

  render(<CaregiverPeople />)
  expect(await screen.findByText('Rana')).toBeInTheDocument()
  expect(screen.getByText('Activity not shared')).toBeInTheDocument()
  expect(screen.queryByText('Phone online')).not.toBeInTheDocument()
  expect(screen.getByText(/Approximate last-known location/)).toBeInTheDocument()
  expect(screen.getByText('Shared with you: emergency alerts, approximate location')).toBeInTheDocument()
  expect(screen.queryByText(/Saved memories shared/)).not.toBeInTheDocument()
  expect(screen.getByRole('button', { name: 'Request voice call' })).toBeDisabled()
})

it('describes permissions in plain words', () => {
  expect(describePermissions(undefined)).toBe('nothing yet')
  expect(describePermissions(noPermissions)).toBe('nothing yet')
  expect(describePermissions({ ...noPermissions, liveLocation: true, shareLocation: true, shareMemories: true }))
    .toBe('live location, saved memories')
})
