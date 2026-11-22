import { afterEach, describe, expect, it, vi } from 'vitest'
import { ApiError, DashboardApi } from './api'

describe('DashboardApi', () => {
  afterEach(() => vi.restoreAllMocks())

  it('sends the access token and parses a real session contract', async () => {
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify({
      authenticated: true,
      userId: '11111111-1111-4111-8111-111111111111',
    }), { status: 200, headers: { 'Content-Type': 'application/json' } }))

    const result = await new DashboardApi('signed-token').session()

    expect(result.authenticated).toBe(true)
    expect(fetchMock.mock.calls[0][0]).toBe('/api/v1/auth/session')
    expect(fetchMock.mock.calls[0][1]).toEqual(expect.objectContaining({ credentials: 'same-origin' }))
    expect(new Headers(fetchMock.mock.calls[0][1]?.headers).get('Authorization')).toBe('Bearer signed-token')
  })

  it('uses same-origin cookies without manufacturing an empty bearer token', async () => {
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify({
      authenticated: true,
      userId: '11111111-1111-4111-8111-111111111111',
      mode: 'local-development',
    }), { status: 200, headers: { 'Content-Type': 'application/json' } }))

    const result = await new DashboardApi().developmentSession()

    expect(result.mode).toBe('local-development')
    const request = fetchMock.mock.calls[0][1]
    expect(request).toEqual(expect.objectContaining({ method: 'POST', credentials: 'same-origin' }))
    expect(new Headers(request?.headers).has('Authorization')).toBe(false)
  })

  it('surfaces backend errors without treating them as data', async () => {
    vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(
      JSON.stringify({ error: 'visual memory is unavailable' }),
      { status: 503, headers: { 'Content-Type': 'application/json' } },
    ))

    await expect(new DashboardApi('signed-token').memories()).rejects.toEqual(
      new ApiError('visual memory is unavailable', 503),
    )
  })

  it('deletes only the selected memory location through the authenticated route', async () => {
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(
      JSON.stringify({ deleted: true }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    ))

    const result = await new DashboardApi('signed-token').deleteMemoryLocation(
      '11111111-1111-4111-8111-111111111111',
    )

    expect(result.deleted).toBe(true)
    expect(fetchMock.mock.calls[0][0]).toBe(
      '/api/v1/memories/11111111-1111-4111-8111-111111111111/location',
    )
    expect(fetchMock.mock.calls[0][1]).toEqual(expect.objectContaining({ method: 'DELETE' }))
    expect(new Headers(fetchMock.mock.calls[0][1]?.headers).get('Authorization')).toBe('Bearer signed-token')
  })

  it('deletes only the selected protected image through the authenticated route', async () => {
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(
      JSON.stringify({ deleted: true }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    ))

    const result = await new DashboardApi('signed-token').deleteMemoryMedia(
      '11111111-1111-4111-8111-111111111111',
    )

    expect(result.deleted).toBe(true)
    expect(fetchMock.mock.calls[0][0]).toBe(
      '/api/v1/memories/11111111-1111-4111-8111-111111111111/media',
    )
    expect(fetchMock.mock.calls[0][1]).toEqual(expect.objectContaining({ method: 'DELETE' }))
    expect(new Headers(fetchMock.mock.calls[0][1]?.headers).get('Authorization')).toBe('Bearer signed-token')
  })

  it('requires the explicit confirmation query for owner-wide memory deletion', async () => {
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(
      JSON.stringify({ deleted: 3 }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    ))

    const result = await new DashboardApi('signed-token').clearMemories()

    expect(result.deleted).toBe(3)
    expect(fetchMock.mock.calls[0][0]).toBe('/api/v1/memories?confirm=true')
    expect(fetchMock.mock.calls[0][1]).toEqual(expect.objectContaining({ method: 'DELETE' }))
  })
})
