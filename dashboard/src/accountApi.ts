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

// Chosen by the person on their phone; everything is off by default.
export type LinkPermissions = {
  shareLocation: boolean
  liveLocation: boolean
  sosAlerts: boolean
  allowCalls: boolean
  shareMemories: boolean
  sharePhotos: boolean
  showActivity: boolean
  shareCamera: boolean
}

export const noPermissions: LinkPermissions = {
  shareLocation: false, liveLocation: false, sosAlerts: false, allowCalls: false,
  shareMemories: false, sharePhotos: false, showActivity: false, shareCamera: false,
}

export function permissionsOf(value: Partial<LinkPermissions>): LinkPermissions {
  return {
    shareLocation: value.shareLocation === true, liveLocation: value.liveLocation === true,
    sosAlerts: value.sosAlerts === true, allowCalls: value.allowCalls === true,
    shareMemories: value.shareMemories === true, sharePhotos: value.sharePhotos === true,
    showActivity: value.showActivity === true, shareCamera: value.shareCamera === true,
  }
}

export type CaregiverLink = LinkPermissions & {
  id: string
  userId: string
  userName: string
  userEmail?: string
  caregiverId?: string
  caregiverName?: string
  caregiverEmail?: string
  status: 'invited' | 'pending' | 'active'
  initiatedBy?: 'user' | 'caregiver'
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
  email?: string
  permissions?: LinkPermissions
  // Present only when the person shares their activity.
  online?: boolean
  assistantActive?: boolean
  lastSeenAt?: string
  shareLocation: boolean
  allowCalls: boolean
  location?: SharedLocation
  locationAgeSeconds?: number
  openAlerts: SosAlert[]
}

export type SharedMemory = {
  summaryAr?: string
  id: string
  createdAt: string
  summary: string
  objectLabels?: string[]
  extractedText?: string
  sceneDescription?: string
  mediaAvailable: boolean
  mediaPath?: string
  latitude?: number
  longitude?: number
}

export type SharedConversation = {
  id: string
  createdAt: string
  question: string
  answer: string
  language: string
  source: string
  usedCloud: boolean
  // The stored face-blurred photo nearest to the frame the answer used
  // (only when photos are shared); seconds after (+) or before (-) it.
  photoPath?: string
  photoOffsetSeconds?: number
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
  setPermissions: (id: string, permissions: LinkPermissions) =>
    send<{ status: string }>(`/account/links/${encodeURIComponent(id)}/permissions`, 'PUT', permissions),
  linkStatus: (id: string) =>
    send<{ linkId: string; status: 'pending' | 'active' | 'declined' | 'removed' }>(`/account/links/${encodeURIComponent(id)}/status`),
  cameraState: (userId: string) =>
    send<{ state: 'none' | 'requested' | 'sharing' | 'declined'; cameraOn: boolean }>(
      `/account/caregiver/users/${encodeURIComponent(userId)}/camera`),
  requestCamera: (userId: string) =>
    send<{ state: string }>(`/account/caregiver/users/${encodeURIComponent(userId)}/camera`, 'POST'),
  stopCamera: (userId: string) =>
    send<{ state: string }>(`/account/caregiver/users/${encodeURIComponent(userId)}/camera`, 'DELETE'),
  cameraFrameUrl: (userId: string) => `${API_ROOT}/account/caregiver/users/${encodeURIComponent(userId)}/camera/frame`,
  cameraStreamUrl: (userId: string) => `${API_ROOT}/account/caregiver/users/${encodeURIComponent(userId)}/camera/stream`,
  rejectLink: (id: string) => send<{ status: string }>(`/account/links/${encodeURIComponent(id)}/reject`, 'POST'),
  caregiverCode: () => send<{ active: boolean; expiresAt?: string }>('/account/links/caregiver-code'),
  createCaregiverCode: () => send<{ code: string; expiresAt: string }>('/account/links/caregiver-code', 'POST'),
  cancelCaregiverCode: () => send<{ active: boolean }>('/account/links/caregiver-code', 'DELETE'),
  // With a query: search by meaning ("red chair", "كرسي"), best matches first.
  sharedMemories: (userId: string, query = '') =>
    send<{ items: SharedMemory[]; photosShared: boolean; locationShared: boolean; mode?: string }>(
      `/account/caregiver/users/${encodeURIComponent(userId)}/memories?limit=20${
        query.trim() ? `&q=${encodeURIComponent(query.trim())}` : ''}`),
  // Read-only; shared together with the saved memories.
  sharedConversations: (userId: string) =>
    send<{ items: SharedConversation[] }>(
      `/account/caregiver/users/${encodeURIComponent(userId)}/conversations?limit=50`),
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
