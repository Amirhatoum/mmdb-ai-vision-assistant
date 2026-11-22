import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import { App } from './App'

afterEach(() => {
  cleanup()
  sessionStorage.clear()
  vi.restoreAllMocks()
})

it('opens an explicit local browser session without exposing a token', async () => {
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
    const path = String(input)
    if (path.endsWith('/auth/session')) {
      return new Response(JSON.stringify({ error: 'authentication required' }), {
        status: 401,
        headers: { 'Content-Type': 'application/json' },
      })
    }
    const payload = path.endsWith('/auth/development-session')
      ? { authenticated: true, userId: '11111111-1111-4111-8111-111111111111', mode: 'local-development' }
      : path.includes('/live/sessions')
      ? { items: [] }
      : {
          status: 'ok', database: 'ready', memory: 'local-text',
          conversation: 'local-text', ai: { status: 'ok' },
          perception: { status: 'unavailable', requests: 0, failures: 0,
            failureRate: 0, averageProcessingMs: 0, lastProcessingMs: 0,
            maximumProcessingMs: 0 }, activeSessions: 0,
          checkedAt: '2026-11-20T00:00:00Z',
        }
    return new Response(JSON.stringify(payload), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    })
  })

  render(<App />)
  await screen.findByRole('heading', { name: 'Operations console' })
  fireEvent.click(screen.getByRole('button', { name: 'Continue on this computer' }))

  await waitFor(() => expect(screen.getByRole('heading', { name: 'Overview' })).toBeInTheDocument())
  expect(sessionStorage.getItem('mmdb.dashboard.token')).toBeNull()
})

it('keeps signed token login as an advanced session-only fallback', async () => {
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
    const path = String(input)
    if (path.endsWith('/auth/session')) {
      const headers = new Headers(init?.headers)
      const authenticated = headers.get('Authorization') === 'Bearer signed-token'
      return new Response(JSON.stringify(authenticated
        ? { authenticated: true, userId: '11111111-1111-4111-8111-111111111111' }
        : { error: 'authentication required' }), {
        status: authenticated ? 200 : 401,
        headers: { 'Content-Type': 'application/json' },
      })
    }
    const payload = path.includes('/live/sessions') ? { items: [] } : {
      status: 'ok', database: 'ready', memory: 'local-text',
      conversation: 'local-text', ai: { status: 'ok' },
      perception: { status: 'unavailable', requests: 0, failures: 0,
        failureRate: 0, averageProcessingMs: 0, lastProcessingMs: 0,
        maximumProcessingMs: 0 }, activeSessions: 0,
      checkedAt: '2026-11-20T00:00:00Z',
    }
    return new Response(JSON.stringify(payload), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    })
  })

  render(<App />)
  await screen.findByRole('heading', { name: 'Operations console' })
  fireEvent.click(screen.getByText('Advanced: use a signed access token'))
  fireEvent.change(screen.getByLabelText('Access token'), { target: { value: 'signed-token' } })
  fireEvent.click(screen.getByRole('button', { name: 'Verify token' }))

  await waitFor(() => expect(screen.getByRole('heading', { name: 'Overview' })).toBeInTheDocument())
  expect(sessionStorage.getItem('mmdb.dashboard.token')).toBe('signed-token')
})

it('shows privacy-safe perception latency and failure telemetry', async () => {
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
    const path = String(input)
    if (path.endsWith('/auth/session')) {
      return new Response(JSON.stringify({
        authenticated: true,
        userId: '11111111-1111-4111-8111-111111111111',
      }), { status: 200, headers: { 'Content-Type': 'application/json' } })
    }
    if (path.endsWith('/system')) {
      return new Response(JSON.stringify({
        status: 'ok',
        database: 'ready',
        memory: 'postgres-vector',
        conversation: 'postgres',
        ai: {
          status: 'ok',
          components: {
            perception: {
              profile: 'balanced',
              device: 'cpu',
              models: {
                general: { status: 'ready' },
                hazard: { status: 'configured' },
              },
              depth: { status: 'ready' },
            },
            ocr: { status: 'ready' },
          },
        },
        perception: {
          status: 'ready',
          requests: 10,
          failures: 1,
          failureRate: 0.1,
          averageProcessingMs: 35.4,
          lastProcessingMs: 42,
          maximumProcessingMs: 80,
          recentSampleCount: 10,
          p95ProcessingMs: 72,
        },
        activeSessions: 0,
        checkedAt: '2026-11-20T00:00:00Z',
      }), { status: 200, headers: { 'Content-Type': 'application/json' } })
    }
    if (path.includes('/live/sessions')) {
      return new Response(JSON.stringify({ items: [{
        sessionId: '22222222-2222-4222-8222-222222222222',
        startedAt: '2026-11-20T00:00:00Z',
        detectionAt: '2026-11-20T00:00:01Z',
        detectionProcessedAt: '2026-11-20T00:00:01.275Z',
        aiProcessingMs: 190,
        pipelineLatencyMs: 275,
        liveViewConsent: false,
        preferences: {
          memoryEnabled: true,
          semanticMemoryConsent: true,
          protectedMediaConsent: false,
          locationMemoryConsent: true,
        },
        objects: [],
      }] }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      })
    }
    return new Response(JSON.stringify({ error: 'not found' }), { status: 404 })
  })

  render(<App />)
  expect(await screen.findByText('42 ms')).toBeInTheDocument()
  expect(screen.getByText('1 / 10')).toBeInTheDocument()
  expect(screen.getByText(/72 ms recent p95/)).toBeInTheDocument()
  expect(screen.getByText('10.0% since the AI service started')).toBeInTheDocument()
  expect(screen.getByText('Pothole specialist')).toBeInTheDocument()
  expect(screen.getByText('balanced · cpu')).toBeInTheDocument()
  fireEvent.click(screen.getByRole('button', { name: 'Live vision' }))
  expect(await screen.findByText(/275 ms capture-to-result · 190 ms AI/)).toBeInTheDocument()
  expect(screen.getByText('Mobile-controlled privacy')).toBeInTheDocument()
})

it('provides confirmed owner-wide visual-memory deletion', async () => {
  vi.spyOn(window, 'confirm').mockReturnValue(true)
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
    const path = String(input)
    let payload: unknown
    if (path.endsWith('/auth/session')) {
      payload = { authenticated: true, userId: '11111111-1111-4111-8111-111111111111' }
    } else if (path === '/api/v1/memories?confirm=true' && init?.method === 'DELETE') {
      payload = { deleted: 2 }
    } else if (path.endsWith('/settings')) {
      payload = {
        memoryRetentionDays: 30,
        embeddingsEnabled: true,
        embeddingProvider: 'local',
        cloudQuestionsEnabled: false,
        sceneAnalysisEnabled: false,
        liveViewRequiresMobileConsent: true,
        rawCameraImagesPersisted: false,
        protectedImagesEnabled: true,
        naturalVoiceEnabled: false,
      }
    } else if (path.includes('/live/sessions')) {
      payload = { items: [] }
    } else {
      payload = {
        status: 'ok', database: 'ready', memory: 'local-text',
        conversation: 'local-text', ai: { status: 'ok' },
        perception: { status: 'unavailable', requests: 0, failures: 0,
          failureRate: 0, averageProcessingMs: 0, lastProcessingMs: 0,
          maximumProcessingMs: 0 }, activeSessions: 0,
        checkedAt: '2026-11-20T00:00:00Z',
      }
    }
    return new Response(JSON.stringify(payload), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    })
  })

  render(<App />)
  await screen.findByRole('heading', { name: 'Overview' })
  fireEvent.click(screen.getByRole('button', { name: /System settings/ }))
  await screen.findByRole('heading', { name: 'System settings' })
  fireEvent.click(screen.getByRole('button', { name: 'Delete all visual memories' }))

  expect(await screen.findByRole('status')).toHaveTextContent(
    'Deleted 2 visual memories and associated private data.',
  )
  expect(window.confirm).toHaveBeenCalledOnce()
})
