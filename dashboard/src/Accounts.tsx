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
  type SharedConversation,
  type SharedMemory,
  type Role,
  type SharedLocation,
  type SignInResult,
} from './accountApi'
import { ApiError } from './api'
import { localTime, t } from './i18n'

function message(error: unknown) {
  return error instanceof Error ? error.message : t('The request could not be completed.', 'ما قدرنا نكمّل الطلب.')
}

function when(value?: string) {
  if (!value) return '—'
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? '—' : localTime(date)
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
      setError(t('The two passwords do not match.', 'كلمتي السر مش متطابقين.'))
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
        <h2 id="recovery-title" className="form-title">{t('Save your recovery code', 'احفظ رمز الاسترجاع')}</h2>
        <p className="login-copy">{t('This code is the only way to reset a forgotten password. It is shown once. Write it down and keep it somewhere safe.', 'هالرمز هو الطريقة الوحيدة لترجّع كلمة السر إذا نسيتها. بيبيّن مرة وحدة. اكتبه وخبّيه بمكان آمن.')}</p>
        <p className="recovery-code" aria-label={t('Recovery code', 'رمز الاسترجاع')}>{issuedCode.code}</p>
        <button className="primary-button login-primary" type="button" onClick={() => onSignedIn(issuedCode.result)}>
          {t('I saved it — continue', 'حفظته، كمّل')}
        </button>
      </div>
    )
  }

  return (
    <form className="account-form" onSubmit={submit} aria-label={t('Account sign-in', 'تسجيل الدخول')}>
      <div className="segmented" role="tablist" aria-label={t('Account action', 'نوع العملية')}>
        {(['signin', 'signup', 'recover'] as Mode[]).map((item) => (
          <button key={item} type="button" role="tab" aria-selected={mode === item}
            className={mode === item ? 'active' : ''} onClick={() => { setMode(item); setError('') }}>
            {item === 'signin' ? t('Sign in', 'تسجيل الدخول') : item === 'signup' ? t('Create account', 'حساب جديد') : t('Forgot password', 'نسيت كلمة السر')}
          </button>
        ))}
      </div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      <label htmlFor="account-email">{t('Email', 'البريد الإلكتروني')}</label>
      <input id="account-email" type="email" autoComplete="username" required value={email} onChange={(event) => setEmail(event.target.value)} />
      {mode === 'signup' && (
        <>
          <label htmlFor="account-name">{t('Your name', 'اسمك')}</label>
          <input id="account-name" autoComplete="name" maxLength={80} value={name} onChange={(event) => setName(event.target.value)} />
          <fieldset className="role-choice">
            <legend>{t('Account type', 'نوع الحساب')}</legend>
            <label><input type="radio" name="role" checked={role === 'caregiver'} onChange={() => setRole('caregiver')} /> {t('Caregiver', 'مرافق')}</label>
            <label><input type="radio" name="role" checked={role === 'user'} onChange={() => setRole('user')} /> {t('Person using MMDB Vision', 'شخص بيستعمل MMDB Vision')}</label>
          </fieldset>
          <label htmlFor="account-language">{t('Language', 'اللغة')}</label>
          <select id="account-language" value={language} onChange={(event) => setLanguage(event.target.value)}>
            <option value="ar">العربية</option>
            <option value="en">English</option>
          </select>
        </>
      )}
      {mode === 'recover' && (
        <>
          <label htmlFor="account-recovery">{t('Recovery code', 'رمز الاسترجاع')}</label>
          <input id="account-recovery" autoComplete="off" spellCheck={false} required value={recoveryCode} onChange={(event) => setRecoveryCode(event.target.value)} placeholder="XXXX-XXXX-XXXX-XXXX" />
        </>
      )}
      <label htmlFor="account-password">{mode === 'recover' ? t('New password', 'كلمة سر جديدة') : t('Password', 'كلمة السر')}</label>
      <input id="account-password" type="password" minLength={mode === 'signin' ? 1 : 8} maxLength={72} required
        autoComplete={mode === 'signin' ? 'current-password' : 'new-password'} value={password} onChange={(event) => setPassword(event.target.value)} />
      {mode !== 'signin' && (
        <>
          <label htmlFor="account-confirm">{t('Repeat password', 'عيد كلمة السر')}</label>
          <input id="account-confirm" type="password" minLength={8} maxLength={72} required autoComplete="new-password" value={confirm} onChange={(event) => setConfirm(event.target.value)} />
        </>
      )}
      <button className="primary-button login-primary" disabled={busy} type="submit">
        {busy ? t('Please wait…', 'لحظة…') : mode === 'signin' ? t('Sign in', 'تسجيل الدخول') : mode === 'signup' ? t('Create account', 'حساب جديد') : t('Reset password', 'غيّر كلمة السر')}
      </button>
    </form>
  )
}

// ---------------------------------------------------------------- map

const TILE = 256
const ZOOM = 16

export function LocationMap({ location, label }: { location: SharedLocation; label: string }) {
  const { x, y } = tileFor(location.latitude, location.longitude, ZOOM)
  // Five columns so the map fills wide screens; the viewport clips the rest.
  const baseX = Math.floor(x) - 2
  const baseY = Math.floor(y) - 1
  const markerLeft = (x - baseX) * TILE
  const markerTop = (y - baseY) * TILE
  const tiles = []
  for (let row = 0; row < 3; row += 1) {
    for (let column = 0; column < 5; column += 1) {
      tiles.push(
        <img key={`${row}-${column}`} alt="" draggable={false} referrerPolicy="no-referrer"
          src={`/api/v1/account/map/${ZOOM}/${baseX + column}/${baseY + row}.png`}
          style={{ left: column * TILE - markerLeft, top: row * TILE - markerTop }} />,
      )
    }
  }
  const link = `https://www.openstreetmap.org/?mlat=${location.latitude.toFixed(5)}&mlon=${location.longitude.toFixed(5)}#map=17/${location.latitude.toFixed(5)}/${location.longitude.toFixed(5)}`
  return (
    <figure className="location-map">
      <div className="map-viewport" role="img" aria-label={`${t('Map showing', 'خريطة')} ${label} ${t('near', 'قرب')} ${location.latitude.toFixed(4)}, ${location.longitude.toFixed(4)}`}>
        <div className="map-tiles">{tiles}</div>
        <span className="map-marker" aria-hidden="true" />
      </div>
      <figcaption>
        <a href={link} target="_blank" rel="noreferrer noopener">{t('Open in OpenStreetMap', 'افتح بـ OpenStreetMap')}</a>
        <span>{t('Map data © OpenStreetMap contributors', 'بيانات الخريطة © OpenStreetMap')}</span>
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
          setNote(t('The audio connection failed. Both devices must be on the same network.', 'فشل الاتصال الصوتي. لازم الجهازين يكونوا على نفس الشبكة.'))
          void end()
        }
      }
      await peer.setLocalDescription(await peer.createOffer())
      await waitForIce(peer)
      const { call } = await accountApi.startCall(user.userId, peer.localDescription?.sdp ?? '')
      callId.current = call.id
      setState('ringing')
      setNote(t(`Waiting for ${user.name || 'the user'} to accept on the phone…`, `عم ننطر ${user.name || 'الشخص'} يقبل عالتلفون…`))
      poller.current = window.setInterval(() => void poll(), 1000)
    } catch (error) {
      setNote(error instanceof DOMException ? t('Microphone access is needed to talk.', 'لازم تسمح بالمايكروفون لتحكي.') : message(error))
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
      setNote(call.state === 'declined' ? t('The user declined the call.', 'الشخص رفض الاتصال.')
        : call.endedBy === 'timeout' ? t('No answer.', 'ما في رد.') : t('The call ended.', 'خلص الاتصال.'))
      callId.current = ''
      cleanup()
      setState('ended')
      return
    }
    if (call.answer && !peer.remoteDescription) {
      void peer.setRemoteDescription({ type: 'answer', sdp: call.answer })
      setNote(t('Connected. You are talking with the user.', 'انوصلتوا. عم تحكي مع الشخص.'))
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
          title={!user.allowCalls ? t('The user has not allowed calls', 'الشخص ما سمح بالاتصالات') : user.online === false ? t('The phone is offline', 'التلفون مش متصل') : undefined}>
          {t('Request voice call', 'اطلب اتصال صوتي')}
        </button>
      ) : (
        <button className="danger-button" type="button" onClick={() => void end()}>{t('End call', 'سكّر الخط')}</button>
      )}
      {state === 'connected' && <span className="status-pill good">{t('On call', 'عالخط')}</span>}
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
      <div className="page-heading"><div><p className="eyebrow">{t('Caregiver', 'مرافق')}</p><h2 id="people-title">{t('People you support', 'الأشخاص اللي بتساعدهم')}</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {loaded && users.length === 0 && (
        <div className="empty-state"><p>{t('No linked people yet. Ask the person to open Settings → Link a caregiver (ربط مرافق) in the MMDB Vision app and create an invitation code, then enter it under “Link a person”.', 'ما في أشخاص مربوطين بعد. خلّي الشخص يفتح الإعدادات ← ربط مرافق بتطبيق MMDB Vision ويعمل رمز دعوة، وبعدين حطّو بصفحة «ربط شخص».')}</p></div>
      )}
      <div className="card-list">
        {users.map((user) => {
          const freshness = locationFreshness(user.locationAgeSeconds)
          const openAlerts = user.openAlerts
          return (
            <article key={user.userId} className={`panel person-card ${openAlerts.some((a) => a.status === 'open') ? 'has-alert' : ''}`}>
              <header className="panel-title">
                <h3>{user.name || t('Unnamed user', 'بلا اسم')}</h3>
                {user.online === undefined ? (
                  <div className="pill-row"><span className="status-pill">{t('Activity not shared', 'النشاط مش مشارك')}</span></div>
                ) : (
                  <div className="pill-row">
                    <span className={`status-pill ${user.online ? 'good' : 'warn'}`}>{user.online ? t('Phone online', 'التلفون متصل') : t('Offline', 'مش متصل')}</span>
                    <span className={`status-pill ${user.assistantActive ? 'good' : 'warn'}`}>{user.assistantActive ? t('Assistant active', 'المساعد شغّال') : t('Assistant idle', 'المساعد مطفي')}</span>
                  </div>
                )}
              </header>
              {user.email && <p className="muted-line">{user.email}</p>}
              <p className="muted-line">{t('Shared with you', 'مشارك معك')}: {describePermissions(user.permissions)}</p>
              {user.online === false && user.lastSeenAt && <p className="muted-line">{t('Last seen', 'آخر ظهور')} {when(user.lastSeenAt)}</p>}
              {openAlerts.map((alert) => (
                <div key={alert.id} className="sos-banner" role="alert">
                  <strong>{alert.kind === 'fall' ? t('Possible fall', 'يمكن وقع') : t('SOS', 'طوارئ')} — {alert.status === 'open' ? t('needs a response', 'بدو رد') : `${t('acknowledged by', 'استلمه')} ${alert.acknowledgedByName ?? t('a caregiver', 'مرافق')}`}</strong>
                  <span>{t('Raised', 'انبعت')} {when(alert.createdAt)}{alert.latitude !== undefined ? ` ${t('at', 'عند')} ${alert.latitude.toFixed(5)}, ${alert.longitude?.toFixed(5)}` : ` ${t('(no location shared)', '(بلا موقع)')}`}</span>
                  <div className="sos-actions">
                    {alert.status === 'open' && <button className="primary-button" type="button" onClick={() => void act(alert.id, 'acknowledge')}>{t("I'm responding", 'عم تابع')}</button>}
                    <button className="ghost-button" type="button" onClick={() => void act(alert.id, 'resolve')}>{t('Mark resolved', 'انحلّت')}</button>
                  </div>
                </div>
              ))}
              {user.shareLocation ? (
                user.location ? (
                  <>
                    <p className={`location-age ${freshness}`}>
                      {user.permissions && !user.permissions.liveLocation ? t('Approximate last-known location (about 1 km)', 'آخر موقع تقريبي (حوالي ١ كم)')
                        : freshness === 'live' ? t('Live location', 'الموقع المباشر') : freshness === 'recent' ? t('Recent location', 'موقع حديث') : t('Stale location', 'موقع قديم')} · {t('updated', 'تحدّث')} {describeAge(user.locationAgeSeconds)}
                      {user.location.accuracyM ? ` · ±${Math.round(user.location.accuracyM)} m` : ''}
                    </p>
                    <LocationMap location={user.location} label={user.name || t('the user', 'الشخص')} />
                  </>
                ) : <p className="muted-line">{t('Location sharing is allowed, but the phone has not sent a location yet.', 'مشاركة الموقع مسموحة، بس التلفون ما بعت موقع بعد.')}</p>
              ) : <p className="muted-line">{t('This person has not shared their location with you.', 'هالشخص ما شارك موقعه معك.')}</p>}
              <div className="person-actions">
                <CallControl user={user} />
                {user.permissions?.shareCamera && <LiveCamera user={user} />}
              </div>
              {user.permissions?.shareMemories && <SharedConversations user={user} />}
              {user.permissions?.shareMemories && <SharedMemories user={user} />}
            </article>
          )
        })}
      </div>
    </section>
  )
}

export function describePermissions(permissions?: LinkPermissions) {
  if (!permissions) return t('nothing yet', 'ولا شي بعد')
  const items = [
    permissions.sosAlerts && t('emergency alerts', 'تنبيهات الطوارئ'),
    permissions.liveLocation ? t('live location', 'الموقع المباشر') : permissions.shareLocation && t('approximate location', 'الموقع التقريبي'),
    permissions.allowCalls && t('voice calls', 'الاتصالات'),
    permissions.showActivity && t('activity', 'النشاط'),
    permissions.shareMemories && t('saved memories', 'الذكريات'),
    permissions.sharePhotos && t('saved photos', 'الصور'),
    permissions.shareCamera && t('live camera', 'الكاميرا المباشرة'),
  ].filter(Boolean)
  return items.length === 0 ? t('nothing yet', 'ولا شي بعد') : items.join(t(', ', '، '))
}

// Live camera: the caregiver asks, the person says yes on the phone, then
// the newest camera frame is fetched a few times a second. The phone shows
// and announces that the camera is shared; either side can stop.
export function LiveCamera({ user }: { user: LinkedUser }) {
  const [state, setState] = useState<'none' | 'requested' | 'sharing' | 'declined' | 'camera_off'>('none')
  const [cameraOn, setCameraOn] = useState(true)
  const [attempt, setAttempt] = useState(0)
  const [note, setNote] = useState('')

  useEffect(() => {
    if (state !== 'requested' && state !== 'sharing') return
    let stopped = false
    const check = () => accountApi.cameraState(user.userId).then((current) => {
      if (stopped) return
      // The phone asks the person first: declined with the camera on means
      // they said no (or did not answer); with it off, the camera was off.
      setState(!current.cameraOn && current.state !== 'sharing'
        ? 'camera_off'
        : current.state as 'requested' | 'sharing' | 'declined' | 'none')
      setCameraOn(current.cameraOn)
    }).catch(() => undefined)
    void check()
    const timer = window.setInterval(() => void check(), 2000)
    return () => {
      stopped = true
      window.clearInterval(timer)
    }
  }, [state, user.userId])

  async function request() {
    try {
      const result = await accountApi.requestCamera(user.userId)
      setState(result.state as 'requested' | 'sharing' | 'camera_off')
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
    }
  }

  // The stream ends when the camera turns off or the connection drops;
  // reconnect a moment later while the share is still on.
  function streamEnded() {
    window.setTimeout(() => setAttempt((value) => value + 1), 1500)
  }

  return (
    <div className="live-camera">
      {state === 'none' || state === 'declined' || state === 'camera_off' ? (
        <>
          {state === 'camera_off' && <p className="notice-banner" role="status">{t(`${user.name}'s camera is off right now. You can view it while their assistant is running.`, `كاميرا ${user.name} مطفية هلق. فيك تشوفها لما يكون المساعد شغّال.`)}</p>}
          {state === 'declined' && <p className="notice-banner" role="status">{t(`${user.name} said no, or did not answer. They may be busy; try again later.`, `${user.name} قال لأ أو ما جاوب. يمكن مشغول، جرّب بعدين.`)}</p>}
          <button className="primary-button" type="button" onClick={() => void request()}>{state === 'none' ? t('View live camera', 'شوف الكاميرا مباشرة') : t('Ask again', 'اطلب مرة تانية')}</button>
        </>
      ) : (
        <>
          {state === 'requested' && <p className="notice-banner" role="status">{t(`Waiting for ${user.name} to accept on their phone… Their phone asks them out loud.`, `عم ننطر ${user.name} يقبل عالتلفون… التلفون عم يسألو بالصوت.`)}</p>}
          {state === 'sharing' && (
            <figure>
              {cameraOn ? (
                <img key={attempt} src={`${accountApi.cameraStreamUrl(user.userId)}?n=${attempt}`} alt={t(`Live camera of ${user.name}`, `كاميرا ${user.name} المباشرة`)} onError={streamEnded} />
              ) : (
                <div className="empty-state"><p>{t(`${user.name}'s camera is off right now.`, `كاميرا ${user.name} مطفية هلق.`)}</p></div>
              )}
              <figcaption><span className="live-dot" aria-hidden="true" /> {t(`Live. ${user.name} accepted and can stop at any time. Faces are blurred.`, `مباشر. ${user.name} وافق وفيه يوقّف أي وقت. الوجوه مغبّشة.`)}</figcaption>
            </figure>
          )}
          <button className="danger-button" type="button" onClick={() => void stop()}>{t('Stop camera', 'وقّف الكاميرا')}</button>
        </>
      )}
      {note && <p className="muted-line" role="status">{note}</p>}
    </div>
  )
}

function SharedMemories({ user }: { user: LinkedUser }) {
  const [items, setItems] = useState<SharedMemory[] | null>(null)
  // Photos open in a centred viewer on the page: a new tab showed the raw
  // file small in the top-left corner.
  const [viewing, setViewing] = useState<SharedMemory | null>(null)
  const [error, setError] = useState('')
  const [query, setQuery] = useState('')
  const [searched, setSearched] = useState('')
  const [searching, setSearching] = useState(false)

  async function load(search = searched) {
    try {
      setItems((await accountApi.sharedMemories(user.userId, search)).items)
      setError('')
    } catch (requestError) {
      setError(message(requestError))
    }
  }

  async function search(event: FormEvent) {
    event.preventDefault()
    setSearching(true)
    setSearched(query.trim())
    await load(query.trim())
    setSearching(false)
  }

  function clearSearch() {
    setQuery('')
    setSearched('')
    void load('')
  }

  // Open by default and refreshed every minute: new automatic memories (with
  // their face-blurred photos) appear without reloading the page. Search
  // results are not refreshed under the caregiver.
  useEffect(() => {
    void load()
    const timer = window.setInterval(() => {
      if (!searched) void load('')
    }, 60000)
    return () => window.clearInterval(timer)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [user.userId, searched])
  const photos = (items ?? []).filter((item) => item.mediaPath)

  return (
    <details className="shared-memories" open>
      <summary>{t(`Saved memories and photos shared by ${user.name || 'this person'}`, `ذكريات وصور ${user.name || 'هالشخص'}`)}{photos.length > 0 ? t(` (${photos.length} photo${photos.length === 1 ? '' : 's'})`, ` (${photos.length} صورة)`) : ''}</summary>
      <form className="memory-search" role="search" onSubmit={(event) => void search(event)}>
        <label htmlFor={`memory-search-${user.userId}`}>{t('Search by meaning', 'دوّر بالمعنى')}</label>
        <input
          id={`memory-search-${user.userId}`}
          type="search"
          value={query}
          placeholder={t('e.g. keys, chair, kitchen, a red sign', 'مثلاً: مفاتيح، كرسي، مطبخ، لافتة حمرا')}
          onChange={(event) => setQuery(event.target.value)}
        />
        <button type="submit" disabled={searching || !query.trim()}>{searching ? t('Searching…', 'عم دوّر…') : t('Search', 'دوّر')}</button>
        {searched && <button type="button" className="ghost-button" onClick={clearSearch}>{t('Show newest', 'الأحدث')}</button>}
      </form>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {searched && items !== null && <p className="muted-line" role="status">{items.length === 0 ? t(`Nothing matches “${searched}”.`, `ما في شي بيطابق «${searched}».`) : t(`Best matches for “${searched}”:`, `أقرب النتائج لـ «${searched}»:`)}</p>}
      {!searched && items !== null && items.length === 0 && <p className="muted-line">{t('Nothing saved yet.', 'ما في شي محفوظ بعد.')}</p>}
      <ul className="memory-list">
        {(items ?? []).map((item) => (
          <li key={item.id}>
            {item.mediaPath
              ? <button className="memory-image-button" type="button" onClick={() => setViewing(item)} aria-label={t('Open photo', 'افتح الصورة')}><img src={item.mediaPath} alt={t(item.summary || 'Saved photo', item.summaryAr || item.summary || 'صورة محفوظة')} width={176} height={132} loading="lazy" /></button>
              : <span className="no-photo" aria-hidden="true">{item.mediaAvailable ? t('photo not shared', 'الصورة مش مشاركة') : t('no photo', 'بلا صورة')}</span>}
            <span>
              <strong>{t(item.summary, item.summaryAr ?? item.summary) || item.sceneDescription || (item.objectLabels ?? []).join(', ') || t('Observation', 'مشاهدة')}</strong>
              <br /><small>{when(item.createdAt)}{item.latitude !== undefined ? ` · ${item.latitude.toFixed(4)}, ${item.longitude?.toFixed(4)}` : ''}</small>
            </span>
          </li>
        ))}
      </ul>
      {viewing?.mediaPath && <div className="memory-viewer-backdrop" role="presentation" onClick={() => setViewing(null)}>
        <section className="memory-viewer" role="dialog" aria-modal="true" aria-label={t('Saved photo', 'صورة محفوظة')} onClick={(event) => event.stopPropagation()}>
          <img src={viewing.mediaPath} alt={t(viewing.summary || 'Saved photo', viewing.summaryAr || viewing.summary || 'صورة محفوظة')} />
          <p>{t(viewing.summary, viewing.summaryAr ?? viewing.summary) || viewing.sceneDescription}<br /><small>{when(viewing.createdAt)}</small></p>
          <div className="memory-viewer-actions">
            <button className="ghost-button" type="button" onClick={() => setViewing(null)}>{t('Close', 'سكّر')}</button>
          </div>
        </section>
      </div>}
    </details>
  )
}

// Photos are stored when the scene changes, so the nearest one may be a few
// seconds away from the frame the answer used: say so.
function photoTiming(offset?: number) {
  const seconds = Math.abs(offset ?? 0)
  if (seconds <= 2) return t('Photo from that moment', 'صورة من نفس اللحظة')
  return (offset ?? 0) > 0
    ? t(`Photo from ${seconds} s later`, `صورة بعد ${seconds} ثانية`)
    : t(`Photo from ${seconds} s earlier`, `صورة قبل ${seconds} ثانية`)
}

// What the person asked the assistant and what it answered, read-only. It
// comes with the saved-memories permission and is refreshed every minute.
function SharedConversations({ user }: { user: LinkedUser }) {
  const [items, setItems] = useState<SharedConversation[] | null>(null)
  const [error, setError] = useState('')
  const [viewing, setViewing] = useState<SharedConversation | null>(null)

  useEffect(() => {
    let active = true
    const load = async () => {
      try {
        const result = await accountApi.sharedConversations(user.userId)
        if (active) { setItems(result.items); setError('') }
      } catch (requestError) {
        if (active) setError(message(requestError))
      }
    }
    void load()
    const timer = window.setInterval(() => void load(), 60000)
    return () => { active = false; window.clearInterval(timer) }
  }, [user.userId])

  return (
    <details className="shared-conversations" open>
      <summary>{t(`Questions and answers of ${user.name || 'this person'}`, `أسئلة وأجوبة ${user.name || 'هالشخص'}`)}{items ? ` (${items.length})` : ''}</summary>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {items !== null && items.length === 0 && <p className="muted-line">{t('No questions yet.', 'ما في أسئلة بعد.')}</p>}
      {items !== null && items.length > 0 && (
        <div className="timeline">
          {items.map((item) => (
            <article key={item.id}>
              <div className="timeline-dot" />
              <div className="conversation-card">
                <div className="memory-meta">
                  <span>{when(item.createdAt)}</span>
                  <span>{item.language.toUpperCase()}</span>
                  <span>{item.source}</span>
                  {item.usedCloud && <span>{t('Cloud reasoning', 'تحليل سحابي')}</span>}
                </div>
                <div className="conversation-body">
                  {item.photoPath && (
                    <button className="memory-image-button" type="button" onClick={() => setViewing(item)} aria-label={t('Open photo', 'افتح الصورة')}>
                      <img src={item.photoPath} alt={t('Photo near this question', 'صورة قريبة من السؤال')} width={120} height={90} loading="lazy" />
                      <small>{photoTiming(item.photoOffsetSeconds)}</small>
                    </button>
                  )}
                  <div>
                    <p className="question">{item.question}</p>
                    <p className="answer">{item.answer}</p>
                  </div>
                </div>
              </div>
            </article>
          ))}
        </div>
      )}
      {viewing?.photoPath && <div className="memory-viewer-backdrop" role="presentation" onClick={() => setViewing(null)}>
        <section className="memory-viewer" role="dialog" aria-modal="true" aria-label={t('Saved photo', 'صورة محفوظة')} onClick={(event) => event.stopPropagation()}>
          <img src={viewing.photoPath} alt={t('Photo near this question', 'صورة قريبة من السؤال')} />
          <p><strong>{viewing.question}</strong><br />{viewing.answer}<br /><small>{when(viewing.createdAt)} · {photoTiming(viewing.photoOffsetSeconds)}</small></p>
          <div className="memory-viewer-actions">
            <button className="ghost-button" type="button" onClick={() => setViewing(null)}>{t('Close', 'سكّر')}</button>
          </div>
        </section>
      </div>}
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
        ? t('Too many wrong codes. Wait 15 minutes, then try again.', 'رموز غلط كتير. استنى ١٥ دقيقة وجرّب.')
        : message(requestError))
    } finally {
      setBusy(false)
    }
  }

  const who = request?.name ?? t('The person', 'الشخص')
  return (
    <section aria-labelledby="link-title">
      <div className="page-heading"><div><p className="eyebrow">{t('Caregiver', 'مرافق')}</p><h2 id="link-title">{t('Link a person', 'ربط شخص')}</h2></div></div>
      <div className="panel narrow-panel">
        <ol className="link-steps">
          <li>{t("On the person's phone:", 'على تلفون الشخص:')} <strong>{t('Settings → Link a caregiver (ربط مرافق) → Create invitation code', 'الإعدادات ← ربط مرافق ← اعمل رمز دعوة')}</strong>.</li>
          <li>{t('Type that code below and press', 'اكتب الرمز تحت واضغط')} <strong>{t('Link', 'اربط')}</strong>.</li>
          <li>{t('The person hears your name and approves you on the phone, choosing what you may see.', 'الشخص بيسمع اسمك وبيوافق عالتلفون، وبيختار شو فيك تشوف.')}</li>
        </ol>
        {error && <p className="error-banner" role="alert">{error}</p>}
        {request?.status === 'pending' && (
          <p className="notice-banner" role="status">{t(`Request sent${request.name ? ` to ${request.name}` : ''}. Waiting for approval on their phone…`, `انبعت الطلب${request.name ? ` لـ ${request.name}` : ''}. عم ننطر الموافقة عالتلفون…`)}</p>
        )}
        {request?.status === 'active' && (
          <div className="success-banner" role="status">
            <p>{t(`${who} approved you. You are now linked.`, `${who} وافق عليك. صرتوا مربوطين.`)}</p>
            {onOpenPeople && <button className="primary-button" type="button" onClick={onOpenPeople}>{t('Open People', 'افتح الأشخاص')}</button>}
          </div>
        )}
        {request?.status === 'declined' && (
          <p className="error-banner" role="alert">{t(`${who} declined the request. Nothing was shared.`, `${who} رفض الطلب. ما انشارك شي.`)}</p>
        )}
        {request?.status === 'removed' && (
          <p className="error-banner" role="alert">{t('This link was removed.', 'هالربط انشال.')}</p>
        )}
        {request?.status !== 'pending' && (
          <form onSubmit={submit} className="inline-form">
            <label htmlFor="invite-code">{t("Code from the person's phone", 'الرمز من تلفون الشخص')}</label>
            <input id="invite-code" autoComplete="off" spellCheck={false} required value={code} onChange={(event) => setCode(event.target.value)} placeholder="XXXX-XXXX" />
            <button className="primary-button" disabled={busy} type="submit">{busy ? t('Linking…', 'عم نربط…') : t('Link', 'اربط')}</button>
          </form>
        )}
      </div>
      <details className="panel narrow-panel secondary-option">
        <summary>{t('Other option: the person types your code on the phone', 'خيار تاني: الشخص بيكتب رمزك عالتلفون')}</summary>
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
      <p>{t("Only if the person cannot read their phone's code to you. Create a code here and read it to them. On the phone they open Link a caregiver (ربط مرافق) and type it under “I have a caregiver's code”. Do not type this code on this page. It works once and expires after 30 minutes.", 'بس إذا الشخص ما فيه يقرألك رمز تلفونه. اعمل رمز هون واقرأه إلو. عالتلفون بيفتح «ربط مرافق» وبيكتبه تحت «معي رمز مرافق». ما تكتب هالرمز بهالصفحة. بيشتغل مرة وحدة وبيخلص بعد ٣٠ دقيقة.')}</p>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {code && (
        <p role="status">{t('Your code', 'رمزك')}: <strong className="recovery-code inline" aria-label={code.code.replace('-', '').split('').join(' ')}>{code.code}</strong> ({t('valid until', 'صالح لـ')} {when(code.expiresAt)})</p>
      )}
      {!code && activeUntil && <p className="muted-line">{t('A code you created earlier is valid until', 'في رمز عملته قبل صالح لـ')} {when(activeUntil)}. {t('Creating a new one replaces it.', 'إذا عملت واحد جديد بيحل محله.')}</p>}
      <div className="sos-actions">
        <button className="primary-button" type="button" onClick={() => void create()}>{t('Create my code', 'اعمل رمزي')}</button>
        {(code || activeUntil) && <button className="ghost-button" type="button" onClick={() => void cancel()}>{t('Cancel code', 'ألغي الرمز')}</button>}
      </div>
    </div>
  )
}

const permissionLabels: [keyof LinkPermissions, string, string][] = [
  ['sosAlerts', 'Emergency alerts', 'تنبيهات الطوارئ'],
  ['shareLocation', 'Approximate location', 'الموقع التقريبي'],
  ['liveLocation', 'Live location', 'الموقع المباشر'],
  ['allowCalls', 'Voice calls', 'الاتصالات'],
  ['showActivity', 'Activity', 'النشاط'],
  ['shareMemories', 'Saved memories', 'الذكريات'],
  ['sharePhotos', 'Saved photos', 'الصور'],
  ['shareCamera', 'Live camera (the phone asks you first)', 'الكاميرا المباشرة (التلفون بيسألك أول)'],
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
      <div className="page-heading"><div><p className="eyebrow">{role === 'caregiver' ? t('Caregiver account', 'حساب مرافق') : t('Account', 'الحساب')}</p><h2 id="account-title">{t('Account and privacy', 'الحساب والخصوصية')}</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {status && <p className="success-banner" role="status">{status}</p>}
      <div className="settings-grid">
        <form className="panel account-panel" onSubmit={(event) => { event.preventDefault(); void run(() => accountApi.updateAccount(name, language), t('Profile saved.', 'انحفظ الملف.')) }}>
          <h3>{t('Profile', 'الملف الشخصي')}</h3>
          <p className="muted-line">{account?.email}</p>
          <label htmlFor="profile-name">{t('Name', 'الاسم')}</label>
          <input id="profile-name" maxLength={80} value={name} onChange={(event) => setName(event.target.value)} />
          <label htmlFor="profile-language">{t('Language', 'اللغة')}</label>
          <select id="profile-language" value={language} onChange={(event) => setLanguage(event.target.value)}>
            <option value="ar">العربية</option>
            <option value="en">English</option>
          </select>
          <button className="primary-button" type="submit">{t('Save profile', 'احفظ')}</button>
        </form>

        <form className="panel account-panel" onSubmit={(event) => {
          event.preventDefault()
          void run(async () => { await accountApi.changePassword(current, next); setCurrent(''); setNext('') },
            t('Password changed. Every other signed-in device was signed out.', 'تغيّرت كلمة السر. كل الأجهزة التانية طلعت من الحساب.'))
        }}>
          <h3>{t('Change password', 'غيّر كلمة السر')}</h3>
          <label htmlFor="current-password">{t('Current password', 'كلمة السر الحالية')}</label>
          <input id="current-password" type="password" autoComplete="current-password" required value={current} onChange={(event) => setCurrent(event.target.value)} />
          <label htmlFor="new-password">{t('New password (8+ characters)', 'كلمة سر جديدة (٨ أحرف أو أكتر)')}</label>
          <input id="new-password" type="password" autoComplete="new-password" minLength={8} maxLength={72} required value={next} onChange={(event) => setNext(event.target.value)} />
          <button className="primary-button" type="submit">{t('Change password', 'غيّر كلمة السر')}</button>
        </form>

        <form className="panel account-panel" onSubmit={(event) => {
          event.preventDefault()
          void run(async () => { const result = await accountApi.newRecoveryCode(recoveryPassword); setRecoveryCode(result.recoveryCode); setRecoveryPassword('') },
            t('New recovery code created. The old one no longer works.', 'انعمل رمز استرجاع جديد. القديم ما عاد يشتغل.'))
        }}>
          <h3>{t('Recovery code', 'رمز الاسترجاع')}</h3>
          <p className="muted-line">{t('Lost your code? Create a new one. You need your password.', 'ضيّعت الرمز؟ اعمل واحد جديد بكلمة السر.')}</p>
          {recoveryCode && <p className="recovery-code">{recoveryCode}</p>}
          <label htmlFor="recovery-password">{t('Password', 'كلمة السر')}</label>
          <input id="recovery-password" type="password" autoComplete="current-password" required value={recoveryPassword} onChange={(event) => setRecoveryPassword(event.target.value)} />
          <button className="ghost-button" type="submit">{t('Create new recovery code', 'اعمل رمز جديد')}</button>
        </form>

        <div className="panel account-panel">
          <h3>{t('Signed-in devices', 'الأجهزة المسجّلة')}</h3>
          <ul className="plain-list">
            {sessions.map((session) => (
              <li key={session.id}>
                <span>{session.client === 'mobile' ? t('Phone app', 'تطبيق التلفون') : t('Browser', 'متصفح')}{session.current ? t(' (this one)', ' (هيدا)') : ''} · {t('last used', 'آخر استعمال')} {when(session.lastSeenAt)}</span>
                {!session.current && <button className="ghost-button small" type="button" onClick={() => void run(() => accountApi.endSession(session.id), t('Device signed out.', 'الجهاز طلع من الحساب.'))}>{t('Sign out', 'تسجيل الخروج')}</button>}
              </li>
            ))}
          </ul>
        </div>

        <div className="panel account-panel wide">
          <h3>{role === 'caregiver' ? t('People you are linked to', 'الأشخاص المربوطين فيك') : t('Caregivers', 'المرافقين')}</h3>
          {role === 'user' && (
            <div className="invite-row">
              <button className="primary-button" type="button" onClick={() => void run(async () => setInvite(await accountApi.invite()), t('Invitation created.', 'انعملت الدعوة.'))}>{t('Create invitation code', 'اعمل رمز دعوة')}</button>
              {invite && <p>{t('Give this code to your caregiver', 'عطي هالرمز للمرافق')}: <strong className="recovery-code inline">{invite.code}</strong> ({t('valid until', 'صالح لـ')} {when(invite.expiresAt)})</p>}
            </div>
          )}
          {links.filter((link) => link.status !== 'invited').length === 0 && <p className="muted-line">{t('No caregiver links.', 'ما في مرافقين مربوطين.')}</p>}
          <ul className="plain-list">
            {links.filter((link) => link.status !== 'invited').map((link) => (
              <li key={link.id} className="link-row">
                <span><strong>{role === 'user' ? link.caregiverName || t('Caregiver', 'مرافق') : link.userName || t('User', 'مستخدم')}</strong> · {link.status === 'pending' ? t('waiting for approval', 'عم ينطر الموافقة') : t('active', 'فعّال')}
                  {(role === 'user' ? link.caregiverEmail : link.userEmail) && ` (${role === 'user' ? link.caregiverEmail : link.userEmail})`}
                  {link.status === 'active' && ` · ${t('shares', 'بيشارك')} ${describePermissions(permissionsOf(link))}`}</span>
                <span className="link-actions">
                  {role === 'user' && link.status === 'active' && permissionLabels.map(([key, label, arabicLabel]) => (
                    <label key={key}><input type="checkbox" checked={link[key]} disabled={key === 'sharePhotos' && !link.shareMemories}
                      onChange={(event) => void run(() => accountApi.setPermissions(link.id, { ...permissionsOf(link), [key]: event.target.checked }), t('Permissions updated.', 'تحدّثت الأذونات.'))} /> {t(label, arabicLabel)}</label>
                  ))}
                  {role === 'user' && link.status === 'pending' && (
                    <>
                      <button className="primary-button small" type="button" onClick={() => void run(() => accountApi.setPermissions(link.id, { ...noPermissions, sosAlerts: true }), t('Caregiver approved with emergency alerts only. Add more below if you want.', 'وافقت عالمرافق للطوارئ بس. فيك تزيد تحت.'))}>{t('Approve (alerts only)', 'وافق (طوارئ بس)')}</button>
                      <button className="ghost-button small" type="button" onClick={() => void run(() => accountApi.rejectLink(link.id), t('Request rejected.', 'انرفض الطلب.'))}>{t('Reject', 'ارفض')}</button>
                    </>
                  )}
                  <button className="danger-button small" type="button" onClick={() => void run(() => accountApi.revokeLink(link.id), t('Link removed.', 'انشال الربط.'))}>{t('Remove', 'شيل')}</button>
                </span>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </section>
  )
}
