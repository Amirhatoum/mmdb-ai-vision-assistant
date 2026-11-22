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
  constructor(private readonly token: string) {}

  private async request<T>(path: string, init?: RequestInit): Promise<T> {
    const response = await fetch(`${API_ROOT}${path}`, {
      ...init,
      headers: {
        Accept: 'application/json',
        Authorization: `Bearer ${this.token}`,
        ...init?.headers,
      },
      cache: 'no-store',
    })
    if (!response.ok) throw new ApiError(await readError(response), response.status)
    return (await response.json()) as T
  }

  session() {
    return this.request<{ authenticated: boolean; userId: string }>('/auth/session')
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
        headers: { Authorization: `Bearer ${this.token}` },
        cache: 'no-store',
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

  deleteMemoryLocation(id: string) {
    return this.request<{ deleted: boolean }>(
      `/memories/${encodeURIComponent(id)}/location`,
      { method: 'DELETE' },
    )
  }

  async memoryMedia(id: string, signal?: AbortSignal) {
    const response = await fetch(`${API_ROOT}/memories/${encodeURIComponent(id)}/media`, {
      headers: { Authorization: `Bearer ${this.token}` },
      cache: 'no-store',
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
      headers: { Authorization: `Bearer ${this.token}` },
      cache: 'no-store',
    })
    if (!response.ok) throw new ApiError(await readError(response), response.status)
    return response.blob()
  }
}
