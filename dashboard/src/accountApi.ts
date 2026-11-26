import { ApiError } from './api'

const API_ROOT = '/api/v1'

export type Role = 'user' | 'caregiver'

export type Account = {
  id: string
  email: string
  role: Role
  displayName: string
  preferredLanguage: 'ar' | 'en'
  createdAt: string
}

export type AccountSession = {
  id: string
  client: 'mobile' | 'dashboard'
  createdAt: string
  lastSeenAt: string
  expiresAt: string
  current: boolean
}

export type CaregiverLink = {
  id: string
  userId: string
  userName: string
  caregiverId?: string
  caregiverName?: string
  status: 'invited' | 'pending' | 'active'
  shareLocation: boolean
  allowCalls: boolean
  createdAt: string
  approvedAt?: string
  inviteExpiresAt?: string
}

export type SharedLocation = {
  latitude: number
  longitude: number
  accuracyM?: number
  recordedAt: string
}

export type SosAlert = {
  id: string
  userId: string
  userName: string
  kind: 'manual' | 'fall'
  status: 'open' | 'acknowledged' | 'resolved' | 'cancelled'
  latitude?: number
  longitude?: number
  createdAt: string
  acknowledgedByName?: string
  acknowledgedAt?: string
}

export type LinkedUser = {
  linkId: string
  userId: string
  name: string
  online: boolean
  assistantActive: boolean
  lastSeenAt?: string
  shareLocation: boolean
  allowCalls: boolean
  location?: SharedLocation
  locationAgeSeconds?: number
  openAlerts: SosAlert[]
}

export type Call = {
  id: string
  userId: string
  caregiverId: string
  caregiverName: string
  state: 'ringing' | 'accepted' | 'connected' | 'declined' | 'ended'
  answer?: string
  endedBy?: string
}

export type SignInResult = {
  userId: string
  role: Role
  recoveryCode?: string
}

async function send<T>(path: string, method = 'GET', body?: unknown): Promise<T> {
  const headers: Record<string, string> = { Accept: 'application/json' }
  if (body !== undefined) headers['Content-Type'] = 'application/json'
  const response = await fetch(`${API_ROOT}${path}`, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
    cache: 'no-store',
    credentials: 'same-origin',
  })
  if (!response.ok) {
    let message = `Request failed (${response.status})`
    try {
      const payload = (await response.json()) as { error?: string }
      if (payload.error) message = payload.error
    } catch {
      // keep the generic message
    }
    throw new ApiError(message, response.status)
  }
  return (await response.json()) as T
}

// Browser sign-in always uses the HttpOnly session cookie; the token never
// reaches JavaScript.
export const accountApi = {
  signIn: (email: string, password: string) =>
    send<SignInResult>('/auth/login', 'POST', { email, password, client: 'dashboard' }),
  signUp: (email: string, password: string, role: Role, displayName: string, language: string) =>
    send<SignInResult>('/auth/signup', 'POST', { email, password, role, displayName, language, client: 'dashboard' }),
  recover: (email: string, recoveryCode: string, newPassword: string) =>
    send<SignInResult>('/auth/recover', 'POST', { email, recoveryCode, newPassword, client: 'dashboard' }),
  account: () => send<{ account: Account }>('/account'),
  updateAccount: (displayName: string, language: string) =>
    send<{ account: Account }>('/account', 'PATCH', { displayName, language }),
  changePassword: (currentPassword: string, newPassword: string) =>
    send<{ otherSessionsEnded: boolean }>('/account/password', 'POST', { currentPassword, newPassword }),
  newRecoveryCode: (password: string) =>
    send<{ recoveryCode: string }>('/account/recovery-code', 'POST', { password }),
  sessions: () => send<{ sessions: AccountSession[] }>('/account/sessions'),
  endSession: (id: string) => send<{ revoked: boolean }>(`/account/sessions/${encodeURIComponent(id)}`, 'DELETE'),
  links: () => send<{ links: CaregiverLink[] }>('/account/links'),
  invite: () => send<{ code: string; expiresAt: string }>('/account/links/invite', 'POST'),
  acceptInvite: (code: string) => send<{ linkId: string }>('/account/links/accept', 'POST', { code }),
  approveLink: (id: string, shareLocation: boolean, allowCalls: boolean) =>
    send<{ status: string }>(`/account/links/${encodeURIComponent(id)}/approve`, 'POST', { shareLocation, allowCalls }),
  revokeLink: (id: string) => send<{ status: string }>(`/account/links/${encodeURIComponent(id)}`, 'DELETE'),
  linkedUsers: () => send<{ users: LinkedUser[]; checkedAt: string }>('/account/caregiver/users'),
  alerts: () => send<{ alerts: SosAlert[] }>('/account/sos'),
  updateAlert: (id: string, action: 'acknowledge' | 'resolve' | 'cancel') =>
    send<{ updated: boolean }>(`/account/sos/${encodeURIComponent(id)}/${action}`, 'POST'),
  startCall: (userId: string, offer: string) => send<{ call: Call }>('/account/calls', 'POST', { userId, offer }),
  call: (id: string) => send<{ call: Call }>(`/account/calls/${encodeURIComponent(id)}`),
  endCall: (id: string) => send<{ call: Call }>(`/account/calls/${encodeURIComponent(id)}/end`, 'POST'),
}

// Web-Mercator tile maths for the small built-in map.
export function tileFor(latitude: number, longitude: number, zoom: number) {
  const scale = 2 ** zoom
  const x = ((longitude + 180) / 360) * scale
  const radians = (latitude * Math.PI) / 180
  const y = ((1 - Math.log(Math.tan(radians) + 1 / Math.cos(radians)) / Math.PI) / 2) * scale
  return { x, y }
}

export function locationFreshness(ageSeconds: number | undefined): 'live' | 'recent' | 'stale' {
  if (ageSeconds === undefined) return 'stale'
  if (ageSeconds <= 120) return 'live'
  if (ageSeconds <= 30 * 60) return 'recent'
  return 'stale'
}

export function describeAge(ageSeconds: number | undefined) {
  if (ageSeconds === undefined) return 'unknown'
  if (ageSeconds < 60) return `${ageSeconds}s ago`
  if (ageSeconds < 3600) return `${Math.round(ageSeconds / 60)} min ago`
  if (ageSeconds < 86400) return `${Math.round(ageSeconds / 3600)} h ago`
  return `${Math.round(ageSeconds / 86400)} days ago`
}
