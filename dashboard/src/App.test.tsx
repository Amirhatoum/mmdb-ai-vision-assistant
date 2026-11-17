import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import { App } from './App'

afterEach(() => {
  sessionStorage.clear()
  vi.restoreAllMocks()
})

it('requires authenticated token verification before showing the console', async () => {
  vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify({
    authenticated: true,
    userId: '11111111-1111-4111-8111-111111111111',
  }), { status: 200, headers: { 'Content-Type': 'application/json' } }))

  render(<App />)
  expect(screen.getByRole('heading', { name: 'Operations console' })).toBeInTheDocument()
  fireEvent.change(screen.getByLabelText('Access token'), { target: { value: 'signed-token' } })
  fireEvent.click(screen.getByRole('button', { name: 'Enter secure console' }))

  await waitFor(() => expect(screen.getByRole('heading', { name: 'Overview' })).toBeInTheDocument())
  expect(sessionStorage.getItem('mmdb.dashboard.token')).toBe('signed-token')
})
