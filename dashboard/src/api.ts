import type {
  ConversationTurn,
  LiveSession,
  MemoryItem,
  Settings,
  SystemStatus,
} from './types'

const API_ROOT = '/api/v1'

export class ApiError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message)
  }
}

async function readError(response: Response): Promise<string> {
  try {
    const payload = (await response.json()) as { error?: string }
    return payload.error || `Request failed (${response.status})`
  } catch {
    return `Request failed (${response.status})`
  }
}

export class DashboardApi {
  constructor(private readonly token = '') {}

  private authorizationHeaders(): Record<string, string> {
    return this.token ? { Authorization: `Bearer ${this.token}` } : {}
  }

  private async request<T>(path: string, init?: RequestInit): Promise<T> {
    const headers = new Headers(init?.headers)
    if (!headers.has('Accept')) headers.set('Accept', 'application/json')
    if (this.token) headers.set('Authorization', `Bearer ${this.token}`)
    const response = await fetch(`${API_ROOT}${path}`, {
      ...init,
      headers,
      cache: 'no-store',
      credentials: 'same-origin',
    })
    if (!response.ok) throw new ApiError(await readError(response), response.status)
    return (await response.json()) as T
  }

  session() {
    return this.request<{ authenticated: boolean; userId: string; role?: 'user' | 'caregiver' | ''; mode?: string }>('/auth/session')
  }

  developmentSession() {
    return this.request<{ authenticated: boolean; userId: string; expiresAt: string; mode: string }>(
      '/auth/development-session',
      { method: 'POST' },
    )
  }

  logout() {
    return this.request<{ signedOut: boolean }>('/auth/logout', { method: 'POST' })
  }

  system() {
    return this.request<SystemStatus>('/system')
  }

  settings() {
    return this.request<Settings>('/settings')
  }

  async liveSessions() {
    const payload = await this.request<{ items: LiveSession[] }>('/live/sessions')
    return payload.items
  }

  async liveFrame(sessionId: string, signal?: AbortSignal) {
    const response = await fetch(
      `${API_ROOT}/live/frame?sessionId=${encodeURIComponent(sessionId)}`,
      {
        headers: this.authorizationHeaders(),
        cache: 'no-store',
        credentials: 'same-origin',
        signal,
      },
    )
    if (!response.ok) throw new ApiError(await readError(response), response.status)
    return response.blob()
  }

  async memories(query = '') {
    const suffix = query ? `?q=${encodeURIComponent(query)}&limit=50` : '?limit=50'
    return this.request<{ mode: string; items: MemoryItem[] }>(`/memories${suffix}`)
  }

  deleteMemory(id: string) {
    return this.request<{ deleted: boolean }>(`/memories/${encodeURIComponent(id)}`, {
      method: 'DELETE',
    })
  }

  clearMemories() {
    return this.request<{ deleted: number }>('/memories?confirm=true', {
      method: 'DELETE',
    })
  }

  deleteMemoryLocation(id: string) {
    return this.request<{ deleted: boolean }>(
      `/memories/${encodeURIComponent(id)}/location`,
      { method: 'DELETE' },
    )
  }

  async memoryMedia(id: string, signal?: AbortSignal) {
    const response = await fetch(`${API_ROOT}/memories/${encodeURIComponent(id)}/media`, {
      headers: this.authorizationHeaders(),
      cache: 'no-store',
      credentials: 'same-origin',
      signal,
    })
    if (!response.ok) throw new ApiError(await readError(response), response.status)
    return response.blob()
  }

  deleteMemoryMedia(id: string) {
    return this.request<{ deleted: boolean }>(
      `/memories/${encodeURIComponent(id)}/media`,
      { method: 'DELETE' },
    )
  }

  async conversations() {
    const payload = await this.request<{ items: ConversationTurn[] }>('/conversations?limit=100')
    return payload.items
  }

  clearConversations() {
    return this.request<{ deleted: number }>('/conversations?confirm=true', {
      method: 'DELETE',
    })
  }

  async downloadExport() {
    const response = await fetch(`${API_ROOT}/export`, {
      headers: this.authorizationHeaders(),
      cache: 'no-store',
      credentials: 'same-origin',
    })
    if (!response.ok) throw new ApiError(await readError(response), response.status)
    return response.blob()
  }
}
