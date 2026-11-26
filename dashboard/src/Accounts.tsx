import { FormEvent, useCallback, useEffect, useRef, useState } from 'react'
import {
  accountApi,
  describeAge,
  locationFreshness,
  tileFor,
  type Account,
  type AccountSession,
  type Call,
  type CaregiverLink,
  type LinkedUser,
  type Role,
  type SharedLocation,
  type SignInResult,
} from './accountApi'

function message(error: unknown) {
  return error instanceof Error ? error.message : 'The request could not be completed.'
}

function when(value?: string) {
  if (!value) return '—'
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? '—' : date.toLocaleString()
}

// ------------------------------------------------------------------ sign in

type Mode = 'signin' | 'signup' | 'recover'

export function AccountSignIn({ onSignedIn }: { onSignedIn: (result: SignInResult) => void }) {
  const [mode, setMode] = useState<Mode>('signin')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [confirm, setConfirm] = useState('')
  const [name, setName] = useState('')
  const [role, setRole] = useState<Role>('caregiver')
  const [language, setLanguage] = useState('ar')
  const [recoveryCode, setRecoveryCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [issuedCode, setIssuedCode] = useState<{ code: string; result: SignInResult } | null>(null)

  async function submit(event: FormEvent) {
    event.preventDefault()
    setError('')
    if (mode !== 'signin' && password !== confirm) {
      setError('The two passwords do not match.')
      return
    }
    setBusy(true)
    try {
      if (mode === 'signin') {
        onSignedIn(await accountApi.signIn(email, password))
      } else if (mode === 'signup') {
        const result = await accountApi.signUp(email, password, role, name, language)
        setIssuedCode({ code: result.recoveryCode ?? '', result })
      } else {
        const result = await accountApi.recover(email, recoveryCode, password)
        setIssuedCode({ code: result.recoveryCode ?? '', result })
      }
    } catch (requestError) {
      setError(message(requestError))
    } finally {
      setBusy(false)
    }
  }

  if (issuedCode) {
    return (
      <div className="account-form" role="region" aria-labelledby="recovery-title">
        <h2 id="recovery-title" className="form-title">Save your recovery code</h2>
        <p className="login-copy">This code is the only way to reset a forgotten password. It is shown once. Write it down and keep it somewhere safe.</p>
        <p className="recovery-code" aria-label="Recovery code">{issuedCode.code}</p>
        <button className="primary-button login-primary" type="button" onClick={() => onSignedIn(issuedCode.result)}>
          I saved it — continue
        </button>
      </div>
    )
  }

  return (
    <form className="account-form" onSubmit={submit} aria-label="Account sign-in">
      <div className="segmented" role="tablist" aria-label="Account action">
        {(['signin', 'signup', 'recover'] as Mode[]).map((item) => (
          <button key={item} type="button" role="tab" aria-selected={mode === item}
            className={mode === item ? 'active' : ''} onClick={() => { setMode(item); setError('') }}>
            {item === 'signin' ? 'Sign in' : item === 'signup' ? 'Create account' : 'Forgot password'}
          </button>
        ))}
      </div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      <label htmlFor="account-email">Email</label>
      <input id="account-email" type="email" autoComplete="username" required value={email} onChange={(event) => setEmail(event.target.value)} />
      {mode === 'signup' && (
        <>
          <label htmlFor="account-name">Your name</label>
          <input id="account-name" autoComplete="name" maxLength={80} value={name} onChange={(event) => setName(event.target.value)} />
          <fieldset className="role-choice">
            <legend>Account type</legend>
            <label><input type="radio" name="role" checked={role === 'caregiver'} onChange={() => setRole('caregiver')} /> Caregiver</label>
            <label><input type="radio" name="role" checked={role === 'user'} onChange={() => setRole('user')} /> Person using MMDB Vision</label>
          </fieldset>
          <label htmlFor="account-language">Language</label>
          <select id="account-language" value={language} onChange={(event) => setLanguage(event.target.value)}>
            <option value="ar">العربية</option>
            <option value="en">English</option>
          </select>
        </>
      )}
      {mode === 'recover' && (
        <>
          <label htmlFor="account-recovery">Recovery code</label>
          <input id="account-recovery" autoComplete="off" spellCheck={false} required value={recoveryCode} onChange={(event) => setRecoveryCode(event.target.value)} placeholder="XXXX-XXXX-XXXX-XXXX" />
        </>
      )}
      <label htmlFor="account-password">{mode === 'recover' ? 'New password' : 'Password'}</label>
      <input id="account-password" type="password" minLength={mode === 'signin' ? 1 : 8} maxLength={72} required
        autoComplete={mode === 'signin' ? 'current-password' : 'new-password'} value={password} onChange={(event) => setPassword(event.target.value)} />
      {mode !== 'signin' && (
        <>
          <label htmlFor="account-confirm">Repeat password</label>
          <input id="account-confirm" type="password" minLength={8} maxLength={72} required autoComplete="new-password" value={confirm} onChange={(event) => setConfirm(event.target.value)} />
        </>
      )}
      <button className="primary-button login-primary" disabled={busy} type="submit">
        {busy ? 'Please wait…' : mode === 'signin' ? 'Sign in' : mode === 'signup' ? 'Create account' : 'Reset password'}
      </button>
    </form>
  )
}

// ---------------------------------------------------------------- map

const TILE = 256
const ZOOM = 16

export function LocationMap({ location, label }: { location: SharedLocation; label: string }) {
  const { x, y } = tileFor(location.latitude, location.longitude, ZOOM)
  const baseX = Math.floor(x) - 1
  const baseY = Math.floor(y) - 1
  const markerLeft = (x - baseX) * TILE
  const markerTop = (y - baseY) * TILE
  const tiles = []
  for (let row = 0; row < 3; row += 1) {
    for (let column = 0; column < 3; column += 1) {
      tiles.push(
        <img key={`${row}-${column}`} alt="" draggable={false} referrerPolicy="no-referrer"
          src={`https://tile.openstreetmap.org/${ZOOM}/${baseX + column}/${baseY + row}.png`}
          style={{ left: column * TILE - markerLeft, top: row * TILE - markerTop }} />,
      )
    }
  }
  const link = `https://www.openstreetmap.org/?mlat=${location.latitude.toFixed(5)}&mlon=${location.longitude.toFixed(5)}#map=17/${location.latitude.toFixed(5)}/${location.longitude.toFixed(5)}`
  return (
    <figure className="location-map">
      <div className="map-viewport" role="img" aria-label={`Map showing ${label} near ${location.latitude.toFixed(4)}, ${location.longitude.toFixed(4)}`}>
        <div className="map-tiles">{tiles}</div>
        <span className="map-marker" aria-hidden="true" />
      </div>
      <figcaption>
        <a href={link} target="_blank" rel="noreferrer noopener">Open in OpenStreetMap</a>
        <span>Map data © OpenStreetMap contributors</span>
      </figcaption>
    </figure>
  )
}

// --------------------------------------------------------------- calls

type CallState = 'idle' | 'connecting' | 'ringing' | 'connected' | 'ended'

function waitForIce(connection: RTCPeerConnection) {
  if (connection.iceGatheringState === 'complete') return Promise.resolve()
  return new Promise<void>((resolve) => {
    const timer = window.setTimeout(resolve, 3000)
    connection.addEventListener('icegatheringstatechange', () => {
      if (connection.iceGatheringState === 'complete') {
        window.clearTimeout(timer)
        resolve()
      }
    })
  })
}

function CallControl({ user }: { user: LinkedUser }) {
  const [state, setState] = useState<CallState>('idle')
  const [note, setNote] = useState('')
  const connection = useRef<RTCPeerConnection | null>(null)
  const microphone = useRef<MediaStream | null>(null)
  const callId = useRef('')
  const poller = useRef<number | undefined>(undefined)
  const audio = useRef<HTMLAudioElement | null>(null)

  const cleanup = useCallback(() => {
    window.clearInterval(poller.current)
    poller.current = undefined
    connection.current?.close()
    connection.current = null
    microphone.current?.getTracks().forEach((track) => track.stop())
    microphone.current = null
  }, [])

  useEffect(() => () => {
    if (callId.current) void accountApi.endCall(callId.current).catch(() => undefined)
    cleanup()
  }, [cleanup])

  async function start() {
    setNote('')
    setState('connecting')
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
        video: false,
      })
      microphone.current = stream
      const peer = new RTCPeerConnection({ iceServers: [] })
      connection.current = peer
      stream.getAudioTracks().forEach((track) => peer.addTrack(track, stream))
      peer.ontrack = (event) => {
        if (audio.current) audio.current.srcObject = event.streams[0] ?? new MediaStream([event.track])
      }
      peer.onconnectionstatechange = () => {
        if (peer.connectionState === 'connected') setState('connected')
        if (peer.connectionState === 'failed') {
          setNote('The audio connection failed. Both devices must be on the same network.')
          void end()
        }
      }
      await peer.setLocalDescription(await peer.createOffer())
      await waitForIce(peer)
      const { call } = await accountApi.startCall(user.userId, peer.localDescription?.sdp ?? '')
      callId.current = call.id
      setState('ringing')
      setNote(`Waiting for ${user.name || 'the user'} to accept on the phone…`)
      poller.current = window.setInterval(() => void poll(), 1000)
    } catch (error) {
      setNote(error instanceof DOMException ? 'Microphone access is needed to talk.' : message(error))
      cleanup()
      setState('idle')
    }
  }

  async function poll() {
    if (!callId.current || !connection.current) return
    try {
      const { call } = await accountApi.call(callId.current)
      handleCall(call)
    } catch {
      // keep polling; a transient failure should not end the call
    }
  }

  function handleCall(call: Call) {
    const peer = connection.current
    if (!peer) return
    if (call.state === 'declined' || call.state === 'ended') {
      setNote(call.state === 'declined' ? 'The user declined the call.'
        : call.endedBy === 'timeout' ? 'No answer.' : 'The call ended.')
      callId.current = ''
      cleanup()
      setState('ended')
      return
    }
    if (call.answer && !peer.remoteDescription) {
      void peer.setRemoteDescription({ type: 'answer', sdp: call.answer })
      setNote('Connected. You are talking with the user.')
    }
  }

  async function end() {
    const id = callId.current
    callId.current = ''
    cleanup()
    setState('ended')
    if (id) await accountApi.endCall(id).catch(() => undefined)
  }

  const active = state === 'connecting' || state === 'ringing' || state === 'connected'
  return (
    <div className="call-control">
      <audio ref={audio} autoPlay />
      {!active ? (
        <button className="primary-button" type="button" disabled={!user.allowCalls || !user.online}
          onClick={() => void start()}
          title={!user.allowCalls ? 'The user has not allowed calls' : !user.online ? 'The phone is offline' : undefined}>
          Request voice call
        </button>
      ) : (
        <button className="danger-button" type="button" onClick={() => void end()}>End call</button>
      )}
      {state === 'connected' && <span className="status-pill good">On call</span>}
      {note && <p className="call-note" role="status">{note}</p>}
    </div>
  )
}

// ------------------------------------------------------- caregiver pages

function alertTone() {
  try {
    const context = new AudioContext()
    const oscillator = context.createOscillator()
    const gain = context.createGain()
    oscillator.frequency.value = 880
    gain.gain.value = 0.15
    oscillator.connect(gain).connect(context.destination)
    oscillator.start()
    oscillator.stop(context.currentTime + 0.6)
  } catch {
    // audio may be blocked until the page is interacted with
  }
}

export function CaregiverPeople() {
  const [users, setUsers] = useState<LinkedUser[]>([])
  const [error, setError] = useState('')
  const [loaded, setLoaded] = useState(false)
  const seenAlerts = useRef<Set<string>>(new Set())

  const refresh = useCallback(async () => {
    try {
      const payload = await accountApi.linkedUsers()
      setUsers(payload.users)
      setError('')
      const fresh = payload.users.flatMap((user) => user.openAlerts)
        .filter((alert) => alert.status === 'open' && !seenAlerts.current.has(alert.id))
      if (fresh.length > 0 && loaded) alertTone()
      payload.users.flatMap((user) => user.openAlerts).forEach((alert) => seenAlerts.current.add(alert.id))
      const open = payload.users.reduce((count, user) => count + user.openAlerts.filter((alert) => alert.status === 'open').length, 0)
      document.title = open > 0 ? `(${open}) SOS — MMDB Vision` : 'MMDB Vision'
    } catch (requestError) {
      setError(message(requestError))
    } finally {
      setLoaded(true)
    }
  }, [loaded])

  useEffect(() => {
    void refresh()
    const timer = window.setInterval(() => void refresh(), 5000)
    return () => window.clearInterval(timer)
  }, [refresh])

  async function act(alertId: string, action: 'acknowledge' | 'resolve') {
    try {
      await accountApi.updateAlert(alertId, action)
      await refresh()
    } catch (requestError) {
      setError(message(requestError))
    }
  }

  return (
    <section aria-labelledby="people-title">
      <div className="page-heading"><div><p className="eyebrow">Caregiver</p><h2 id="people-title">People you support</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {loaded && users.length === 0 && (
        <div className="empty-state"><p>No linked people yet. Ask the person to create an invitation code in the MMDB Vision app (Settings → Caregivers), then enter it under “Link a person”.</p></div>
      )}
      <div className="card-list">
        {users.map((user) => {
          const freshness = locationFreshness(user.locationAgeSeconds)
          const openAlerts = user.openAlerts
          return (
            <article key={user.userId} className={`panel person-card ${openAlerts.some((a) => a.status === 'open') ? 'has-alert' : ''}`}>
              <header className="panel-title">
                <h3>{user.name || 'Unnamed user'}</h3>
                <div className="pill-row">
                  <span className={`status-pill ${user.online ? 'good' : 'warn'}`}>{user.online ? 'Phone online' : 'Offline'}</span>
                  <span className={`status-pill ${user.assistantActive ? 'good' : 'warn'}`}>{user.assistantActive ? 'Assistant active' : 'Assistant idle'}</span>
                </div>
              </header>
              {!user.online && user.lastSeenAt && <p className="muted-line">Last seen {when(user.lastSeenAt)}</p>}
              {openAlerts.map((alert) => (
                <div key={alert.id} className="sos-banner" role="alert">
                  <strong>{alert.kind === 'fall' ? 'Possible fall' : 'SOS'} — {alert.status === 'open' ? 'needs a response' : `acknowledged by ${alert.acknowledgedByName ?? 'a caregiver'}`}</strong>
                  <span>Raised {when(alert.createdAt)}{alert.latitude !== undefined ? ` at ${alert.latitude.toFixed(5)}, ${alert.longitude?.toFixed(5)}` : ' (no location shared)'}</span>
                  <div className="sos-actions">
                    {alert.status === 'open' && <button className="primary-button" type="button" onClick={() => void act(alert.id, 'acknowledge')}>I'm responding</button>}
                    <button className="ghost-button" type="button" onClick={() => void act(alert.id, 'resolve')}>Mark resolved</button>
                  </div>
                </div>
              ))}
              {user.shareLocation ? (
                user.location ? (
                  <>
                    <p className={`location-age ${freshness}`}>
                      {freshness === 'live' ? 'Live location' : freshness === 'recent' ? 'Recent location' : 'Stale location'} · updated {describeAge(user.locationAgeSeconds)}
                      {user.location.accuracyM ? ` · ±${Math.round(user.location.accuracyM)} m` : ''}
                    </p>
                    <LocationMap location={user.location} label={user.name || 'the user'} />
                  </>
                ) : <p className="muted-line">Location sharing is allowed, but the phone has not sent a location yet.</p>
              ) : <p className="muted-line">This person has not shared their location with you.</p>}
              <CallControl user={user} />
            </article>
          )
        })}
      </div>
    </section>
  )
}

export function LinkPerson() {
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [done, setDone] = useState(false)

  async function submit(event: FormEvent) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      await accountApi.acceptInvite(code)
      setDone(true)
      setCode('')
    } catch (requestError) {
      setError(message(requestError))
    } finally {
      setBusy(false)
    }
  }

  return (
    <section aria-labelledby="link-title">
      <div className="page-heading"><div><p className="eyebrow">Caregiver</p><h2 id="link-title">Link a person</h2></div></div>
      <div className="panel narrow-panel">
        <p>The person creates an 8-character invitation code in the MMDB Vision app. Enter it here. They then approve you on their phone and choose whether you may see their location or call them.</p>
        {error && <p className="error-banner" role="alert">{error}</p>}
        {done && <p className="success-banner" role="status">Request sent. It becomes active once the person approves it on their phone.</p>}
        <form onSubmit={submit} className="inline-form">
          <label htmlFor="invite-code">Invitation code</label>
          <input id="invite-code" autoComplete="off" spellCheck={false} required value={code} onChange={(event) => setCode(event.target.value)} placeholder="XXXX-XXXX" />
          <button className="primary-button" disabled={busy} type="submit">{busy ? 'Linking…' : 'Link'}</button>
        </form>
      </div>
    </section>
  )
}

// ---------------------------------------------------------- account page

export function AccountPage({ role }: { role: Role }) {
  const [account, setAccount] = useState<Account | null>(null)
  const [sessions, setSessions] = useState<AccountSession[]>([])
  const [links, setLinks] = useState<CaregiverLink[]>([])
  const [invite, setInvite] = useState<{ code: string; expiresAt: string } | null>(null)
  const [name, setName] = useState('')
  const [language, setLanguage] = useState('ar')
  const [current, setCurrent] = useState('')
  const [next, setNext] = useState('')
  const [recoveryPassword, setRecoveryPassword] = useState('')
  const [recoveryCode, setRecoveryCode] = useState('')
  const [status, setStatus] = useState('')
  const [error, setError] = useState('')

  const refresh = useCallback(async () => {
    try {
      const [profile, sessionList, linkList] = await Promise.all([accountApi.account(), accountApi.sessions(), accountApi.links()])
      setAccount(profile.account)
      setName(profile.account.displayName)
      setLanguage(profile.account.preferredLanguage)
      setSessions(sessionList.sessions)
      setLinks(linkList.links)
    } catch (requestError) {
      setError(message(requestError))
    }
  }, [])

  useEffect(() => { void refresh() }, [refresh])

  async function run(action: () => Promise<unknown>, success: string) {
    setError('')
    setStatus('')
    try {
      await action()
      setStatus(success)
      await refresh()
    } catch (requestError) {
      setError(message(requestError))
    }
  }

  return (
    <section aria-labelledby="account-title">
      <div className="page-heading"><div><p className="eyebrow">{role === 'caregiver' ? 'Caregiver account' : 'Account'}</p><h2 id="account-title">Account and privacy</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {status && <p className="success-banner" role="status">{status}</p>}
      <div className="settings-grid">
        <form className="panel account-panel" onSubmit={(event) => { event.preventDefault(); void run(() => accountApi.updateAccount(name, language), 'Profile saved.') }}>
          <h3>Profile</h3>
          <p className="muted-line">{account?.email}</p>
          <label htmlFor="profile-name">Name</label>
          <input id="profile-name" maxLength={80} value={name} onChange={(event) => setName(event.target.value)} />
          <label htmlFor="profile-language">Language</label>
          <select id="profile-language" value={language} onChange={(event) => setLanguage(event.target.value)}>
            <option value="ar">العربية</option>
            <option value="en">English</option>
          </select>
          <button className="primary-button" type="submit">Save profile</button>
        </form>

        <form className="panel account-panel" onSubmit={(event) => {
          event.preventDefault()
          void run(async () => { await accountApi.changePassword(current, next); setCurrent(''); setNext('') },
            'Password changed. Every other signed-in device was signed out.')
        }}>
          <h3>Change password</h3>
          <label htmlFor="current-password">Current password</label>
          <input id="current-password" type="password" autoComplete="current-password" required value={current} onChange={(event) => setCurrent(event.target.value)} />
          <label htmlFor="new-password">New password (8+ characters)</label>
          <input id="new-password" type="password" autoComplete="new-password" minLength={8} maxLength={72} required value={next} onChange={(event) => setNext(event.target.value)} />
          <button className="primary-button" type="submit">Change password</button>
        </form>

        <form className="panel account-panel" onSubmit={(event) => {
          event.preventDefault()
          void run(async () => { const result = await accountApi.newRecoveryCode(recoveryPassword); setRecoveryCode(result.recoveryCode); setRecoveryPassword('') },
            'New recovery code created. The old one no longer works.')
        }}>
          <h3>Recovery code</h3>
          <p className="muted-line">Lost your code? Create a new one. You need your password.</p>
          {recoveryCode && <p className="recovery-code">{recoveryCode}</p>}
          <label htmlFor="recovery-password">Password</label>
          <input id="recovery-password" type="password" autoComplete="current-password" required value={recoveryPassword} onChange={(event) => setRecoveryPassword(event.target.value)} />
          <button className="ghost-button" type="submit">Create new recovery code</button>
        </form>

        <div className="panel account-panel">
          <h3>Signed-in devices</h3>
          <ul className="plain-list">
            {sessions.map((session) => (
              <li key={session.id}>
                <span>{session.client === 'mobile' ? 'Phone app' : 'Browser'}{session.current ? ' (this one)' : ''} · last used {when(session.lastSeenAt)}</span>
                {!session.current && <button className="ghost-button small" type="button" onClick={() => void run(() => accountApi.endSession(session.id), 'Device signed out.')}>Sign out</button>}
              </li>
            ))}
          </ul>
        </div>

        <div className="panel account-panel wide">
          <h3>{role === 'caregiver' ? 'People you are linked to' : 'Caregivers'}</h3>
          {role === 'user' && (
            <div className="invite-row">
              <button className="primary-button" type="button" onClick={() => void run(async () => setInvite(await accountApi.invite()), 'Invitation created.')}>Create invitation code</button>
              {invite && <p>Give this code to your caregiver: <strong className="recovery-code inline">{invite.code}</strong> (valid until {when(invite.expiresAt)})</p>}
            </div>
          )}
          {links.filter((link) => link.status !== 'invited').length === 0 && <p className="muted-line">No caregiver links.</p>}
          <ul className="plain-list">
            {links.filter((link) => link.status !== 'invited').map((link) => (
              <li key={link.id} className="link-row">
                <span><strong>{role === 'user' ? link.caregiverName || 'Caregiver' : link.userName || 'User'}</strong> · {link.status === 'pending' ? 'waiting for approval' : 'active'}
                  {link.status === 'active' && ` · location ${link.shareLocation ? 'shared' : 'not shared'} · calls ${link.allowCalls ? 'allowed' : 'off'}`}</span>
                <span className="link-actions">
                  {role === 'user' && (
                    <>
                      <label><input type="checkbox" checked={link.shareLocation} onChange={(event) => void run(() => accountApi.approveLink(link.id, event.target.checked, link.allowCalls), 'Permissions updated.')} /> Share location</label>
                      <label><input type="checkbox" checked={link.allowCalls} onChange={(event) => void run(() => accountApi.approveLink(link.id, link.shareLocation, event.target.checked), 'Permissions updated.')} /> Allow calls</label>
                      {link.status === 'pending' && <button className="primary-button small" type="button" onClick={() => void run(() => accountApi.approveLink(link.id, link.shareLocation, link.allowCalls), 'Caregiver approved.')}>Approve</button>}
                    </>
                  )}
                  <button className="danger-button small" type="button" onClick={() => void run(() => accountApi.revokeLink(link.id), 'Link removed.')}>Remove</button>
                </span>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </section>
  )
}
