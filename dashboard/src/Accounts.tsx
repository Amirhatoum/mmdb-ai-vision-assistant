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
  type LinkPermissions,
  noPermissions,
  permissionsOf,
  type SharedMemory,
  type Role,
  type SharedLocation,
  type SignInResult,
} from './accountApi'
import { ApiError } from './api'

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
        <button className="primary-button" type="button" disabled={!user.allowCalls || user.online === false}
          onClick={() => void start()}
          title={!user.allowCalls ? 'The user has not allowed calls' : user.online === false ? 'The phone is offline' : undefined}>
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
        <div className="empty-state"><p>No linked people yet. Ask the person to open More → Link a caregiver (ربط مرافق) in the MMDB Vision app and create an invitation code, then enter it under “Link a person”.</p></div>
      )}
      <div className="card-list">
        {users.map((user) => {
          const freshness = locationFreshness(user.locationAgeSeconds)
          const openAlerts = user.openAlerts
          return (
            <article key={user.userId} className={`panel person-card ${openAlerts.some((a) => a.status === 'open') ? 'has-alert' : ''}`}>
              <header className="panel-title">
                <h3>{user.name || 'Unnamed user'}</h3>
                {user.online === undefined ? (
                  <div className="pill-row"><span className="status-pill">Activity not shared</span></div>
                ) : (
                  <div className="pill-row">
                    <span className={`status-pill ${user.online ? 'good' : 'warn'}`}>{user.online ? 'Phone online' : 'Offline'}</span>
                    <span className={`status-pill ${user.assistantActive ? 'good' : 'warn'}`}>{user.assistantActive ? 'Assistant active' : 'Assistant idle'}</span>
                  </div>
                )}
              </header>
              {user.email && <p className="muted-line">{user.email}</p>}
              <p className="muted-line">Shared with you: {describePermissions(user.permissions)}</p>
              {user.online === false && user.lastSeenAt && <p className="muted-line">Last seen {when(user.lastSeenAt)}</p>}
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
                      {user.permissions && !user.permissions.liveLocation ? 'Approximate last-known location (about 1 km)'
                        : freshness === 'live' ? 'Live location' : freshness === 'recent' ? 'Recent location' : 'Stale location'} · updated {describeAge(user.locationAgeSeconds)}
                      {user.location.accuracyM ? ` · ±${Math.round(user.location.accuracyM)} m` : ''}
                    </p>
                    <LocationMap location={user.location} label={user.name || 'the user'} />
                  </>
                ) : <p className="muted-line">Location sharing is allowed, but the phone has not sent a location yet.</p>
              ) : <p className="muted-line">This person has not shared their location with you.</p>}
              <CallControl user={user} />
              {user.permissions?.shareCamera && <LiveCamera user={user} />}
              {user.permissions?.shareMemories && <SharedMemories user={user} />}
            </article>
          )
        })}
      </div>
    </section>
  )
}

export function describePermissions(permissions?: LinkPermissions) {
  if (!permissions) return 'nothing yet'
  const items = [
    permissions.sosAlerts && 'emergency alerts',
    permissions.liveLocation ? 'live location' : permissions.shareLocation && 'approximate location',
    permissions.allowCalls && 'voice calls',
    permissions.showActivity && 'activity',
    permissions.shareMemories && 'saved memories',
    permissions.sharePhotos && 'saved photos',
    permissions.shareCamera && 'live camera (asks each time)',
  ].filter(Boolean)
  return items.length === 0 ? 'nothing yet' : items.join(', ')
}

// Live camera: the caregiver asks, the person says yes on the phone, then
// the newest camera frame is fetched a few times a second. The phone shows
// and announces that the camera is shared; either side can stop.
export function LiveCamera({ user }: { user: LinkedUser }) {
  const [state, setState] = useState<'none' | 'requested' | 'sharing' | 'declined'>('none')
  const [frame, setFrame] = useState<string | null>(null)
  const [note, setNote] = useState('')
  const [fps, setFps] = useState(0)
  const frameRef = useRef<string | null>(null)

  useEffect(() => {
    if (state !== 'requested' && state !== 'sharing') return
    let stopped = false
    const timer = window.setInterval(() => {
      accountApi.cameraState(user.userId).then((current) => {
        if (!stopped) setState(current.state)
      }).catch(() => undefined)
    }, 2000)
    return () => {
      stopped = true
      window.clearInterval(timer)
    }
  }, [state, user.userId])

  useEffect(() => {
    if (state !== 'sharing') return
    let stopped = false
    let count = 0
    const started = performance.now()
    const next = async () => {
      while (!stopped) {
        try {
          const response = await fetch(accountApi.cameraFrameUrl(user.userId), { cache: 'no-store', credentials: 'same-origin' })
          if (response.ok) {
            const url = URL.createObjectURL(await response.blob())
            if (frameRef.current) URL.revokeObjectURL(frameRef.current)
            frameRef.current = url
            if (!stopped) {
              setFrame(url)
              setNote('')
              count += 1
              setFps(Math.round((count / ((performance.now() - started) / 1000)) * 10) / 10)
            }
          } else if (response.status === 404) {
            setNote('The camera is off. The person needs to start the assistant.')
            await new Promise((resolve) => window.setTimeout(resolve, 1500))
          } else {
            setNote('Camera sharing ended.')
            setState('none')
            return
          }
        } catch {
          await new Promise((resolve) => window.setTimeout(resolve, 1500))
        }
        await new Promise((resolve) => window.setTimeout(resolve, 200))
      }
    }
    void next()
    return () => {
      stopped = true
    }
  }, [state, user.userId])

  useEffect(() => () => {
    if (frameRef.current) URL.revokeObjectURL(frameRef.current)
  }, [])

  async function request() {
    try {
      const result = await accountApi.requestCamera(user.userId)
      setState(result.state as 'requested' | 'sharing')
      setNote('')
    } catch (requestError) {
      setNote(message(requestError))
    }
  }

  async function stop() {
    try {
      await accountApi.stopCamera(user.userId)
    } finally {
      setState('none')
      setFrame(null)
    }
  }

  return (
    <div className="live-camera">
      {state === 'none' || state === 'declined' ? (
        <>
          {state === 'declined' && <p className="muted-line" role="status">{user.name} declined camera sharing.</p>}
          <button className="primary-button" type="button" onClick={() => void request()}>View live camera</button>
        </>
      ) : (
        <>
          {state === 'requested' && <p className="notice-banner" role="status">Waiting for {user.name} to accept on the phone…</p>}
          {state === 'sharing' && (
            <figure>
              {frame ? <img src={frame} alt={`Live camera of ${user.name}`} /> : <div className="empty-state"><p>Connecting…</p></div>}
              <figcaption>Live camera, about {fps} frames per second. {user.name} hears that you are watching and can stop at any time.</figcaption>
            </figure>
          )}
          <button className="danger-button" type="button" onClick={() => void stop()}>Stop camera</button>
        </>
      )}
      {note && <p className="muted-line" role="status">{note}</p>}
    </div>
  )
}

function SharedMemories({ user }: { user: LinkedUser }) {
  const [items, setItems] = useState<SharedMemory[] | null>(null)
  const [error, setError] = useState('')

  async function load() {
    try {
      setItems((await accountApi.sharedMemories(user.userId)).items)
      setError('')
    } catch (requestError) {
      setError(message(requestError))
    }
  }

  return (
    <details className="shared-memories" onToggle={(event) => { if ((event.target as HTMLDetailsElement).open && items === null) void load() }}>
      <summary>Saved memories shared by {user.name || 'this person'}</summary>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {items !== null && items.length === 0 && <p className="muted-line">Nothing saved yet.</p>}
      <ul className="memory-list">
        {(items ?? []).map((item) => (
          <li key={item.id}>
            {item.mediaPath
              ? <img src={item.mediaPath} alt={item.summary || 'Saved photo'} width={96} height={72} loading="lazy" />
              : <span className="no-photo" aria-hidden="true">{item.mediaAvailable ? 'photo not shared' : 'no photo'}</span>}
            <span>
              <strong>{item.summary || item.sceneDescription || (item.objectLabels ?? []).join(', ') || 'Observation'}</strong>
              <br /><small>{when(item.createdAt)}{item.latitude !== undefined ? ` · ${item.latitude.toFixed(4)}, ${item.longitude?.toFixed(4)}` : ''}</small>
            </span>
          </li>
        ))}
      </ul>
    </details>
  )
}

type RequestState = { linkId: string; status: string; name?: string }

export function LinkPerson({ onOpenPeople }: { onOpenPeople?: () => void } = {}) {
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [request, setRequest] = useState<RequestState | null>(null)

  // Follow the request until the person approves or declines it on the phone.
  const pendingId = request?.status === 'pending' ? request.linkId : undefined
  useEffect(() => {
    if (!pendingId) return
    let stopped = false
    const check = async () => {
      try {
        const [status, { links }] = await Promise.all([accountApi.linkStatus(pendingId), accountApi.links()])
        const name = links.find((link) => link.id === pendingId)?.userName
        if (!stopped) setRequest((current) => current && current.linkId === pendingId
          ? { ...current, status: status.status, name: name ?? current.name }
          : current)
      } catch {
        // keep waiting; the next check retries
      }
    }
    void check()
    const timer = window.setInterval(() => void check(), 4000)
    return () => {
      stopped = true
      window.clearInterval(timer)
    }
  }, [pendingId])

  async function submit(event: FormEvent) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const result = await accountApi.acceptInvite(code)
      setRequest({ linkId: result.linkId, status: 'pending' })
      setCode('')
    } catch (requestError) {
      setError(requestError instanceof ApiError && requestError.status === 429
        ? 'Too many wrong codes. Wait 15 minutes, then try again.'
        : message(requestError))
    } finally {
      setBusy(false)
    }
  }

  const who = request?.name ?? 'The person'
  return (
    <section aria-labelledby="link-title">
      <div className="page-heading"><div><p className="eyebrow">Caregiver</p><h2 id="link-title">Link a person</h2></div></div>
      <div className="panel narrow-panel">
        <ol className="link-steps">
          <li>On the person's phone: <strong>More → Link a caregiver (ربط مرافق) → Create invitation code</strong>.</li>
          <li>Type that code below and press <strong>Link</strong>.</li>
          <li>The person hears your name and approves you on the phone, choosing what you may see.</li>
        </ol>
        {error && <p className="error-banner" role="alert">{error}</p>}
        {request?.status === 'pending' && (
          <p className="notice-banner" role="status">Request sent{request.name ? ` to ${request.name}` : ''}. Waiting for approval on their phone…</p>
        )}
        {request?.status === 'active' && (
          <div className="success-banner" role="status">
            <p>{who} approved you. You are now linked.</p>
            {onOpenPeople && <button className="primary-button" type="button" onClick={onOpenPeople}>Open People</button>}
          </div>
        )}
        {request?.status === 'declined' && (
          <p className="error-banner" role="alert">{who} declined the request. Nothing was shared.</p>
        )}
        {request?.status === 'removed' && (
          <p className="error-banner" role="alert">This link was removed.</p>
        )}
        {request?.status !== 'pending' && (
          <form onSubmit={submit} className="inline-form">
            <label htmlFor="invite-code">Code from the person's phone</label>
            <input id="invite-code" autoComplete="off" spellCheck={false} required value={code} onChange={(event) => setCode(event.target.value)} placeholder="XXXX-XXXX" />
            <button className="primary-button" disabled={busy} type="submit">{busy ? 'Linking…' : 'Link'}</button>
          </form>
        )}
      </div>
      <details className="panel narrow-panel secondary-option">
        <summary>Other option: the person types your code on the phone</summary>
        <CaregiverCode />
      </details>
    </section>
  )
}

// Reverse direction: the caregiver creates a code and the person enters it
// in the app ("Link a caregiver"). The person still approves on the phone.
function CaregiverCode() {
  const [code, setCode] = useState<{ code: string; expiresAt: string } | null>(null)
  const [activeUntil, setActiveUntil] = useState<string | undefined>()
  const [error, setError] = useState('')

  useEffect(() => {
    accountApi.caregiverCode().then((status) => setActiveUntil(status.active ? status.expiresAt : undefined)).catch(() => undefined)
  }, [])

  async function create() {
    try {
      const created = await accountApi.createCaregiverCode()
      setCode(created)
      setActiveUntil(created.expiresAt)
      setError('')
    } catch (requestError) {
      setError(message(requestError))
    }
  }

  async function cancel() {
    try {
      await accountApi.cancelCaregiverCode()
      setCode(null)
      setActiveUntil(undefined)
    } catch (requestError) {
      setError(message(requestError))
    }
  }

  return (
    <div>
      <p>Only if the person cannot read their phone's code to you. Create a code here and read it to them. On the phone they open <strong>Link a caregiver (ربط مرافق)</strong> and type it under “I have a caregiver's code”. Do not type this code on this page. It works once and expires after 30 minutes.</p>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {code && (
        <p role="status">Your code: <strong className="recovery-code inline" aria-label={code.code.replace('-', '').split('').join(' ')}>{code.code}</strong> (valid until {when(code.expiresAt)})</p>
      )}
      {!code && activeUntil && <p className="muted-line">A code you created earlier is valid until {when(activeUntil)}. Creating a new one replaces it.</p>}
      <div className="sos-actions">
        <button className="primary-button" type="button" onClick={() => void create()}>Create my code</button>
        {(code || activeUntil) && <button className="ghost-button" type="button" onClick={() => void cancel()}>Cancel code</button>}
      </div>
    </div>
  )
}

const permissionLabels: [keyof LinkPermissions, string][] = [
  ['sosAlerts', 'Emergency alerts'],
  ['shareLocation', 'Approximate location'],
  ['liveLocation', 'Live location'],
  ['allowCalls', 'Voice calls'],
  ['showActivity', 'Activity'],
  ['shareMemories', 'Saved memories'],
  ['sharePhotos', 'Saved photos'],
  ['shareCamera', 'Live camera (asks on the phone each time)'],
]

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
                  {(role === 'user' ? link.caregiverEmail : link.userEmail) && ` (${role === 'user' ? link.caregiverEmail : link.userEmail})`}
                  {link.status === 'active' && ` · shares ${describePermissions(permissionsOf(link))}`}</span>
                <span className="link-actions">
                  {role === 'user' && link.status === 'active' && permissionLabels.map(([key, label]) => (
                    <label key={key}><input type="checkbox" checked={link[key]} disabled={key === 'sharePhotos' && !link.shareMemories}
                      onChange={(event) => void run(() => accountApi.setPermissions(link.id, { ...permissionsOf(link), [key]: event.target.checked }), 'Permissions updated.')} /> {label}</label>
                  ))}
                  {role === 'user' && link.status === 'pending' && (
                    <>
                      <button className="primary-button small" type="button" onClick={() => void run(() => accountApi.setPermissions(link.id, { ...noPermissions, sosAlerts: true }), 'Caregiver approved with emergency alerts only. Add more below if you want.')}>Approve (alerts only)</button>
                      <button className="ghost-button small" type="button" onClick={() => void run(() => accountApi.rejectLink(link.id), 'Request rejected.')}>Reject</button>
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
