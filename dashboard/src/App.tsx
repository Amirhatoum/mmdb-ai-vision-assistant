import { FormEvent, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { ApiError, DashboardApi } from './api'
import { AccountPage, AccountSignIn, CaregiverPeople, LinkPerson } from './Accounts'
import { accountApi, type Role } from './accountApi'
import { aiReadinessSummary } from './health'
import { observationFreshness } from './telemetry'
import type {
  ConversationTurn,
  LiveSession,
  MemoryItem,
  Settings,
  SystemStatus,
} from './types'

type Page = 'overview' | 'live' | 'memories' | 'conversations' | 'settings' | 'people' | 'link' | 'account'

const pages: { id: Page; label: string; glyph: string }[] = [
  { id: 'overview', label: 'Overview', glyph: '⌁' },
  { id: 'live', label: 'Live vision', glyph: '◉' },
  { id: 'memories', label: 'Memories', glyph: '◇' },
  { id: 'conversations', label: 'Conversations', glyph: '◌' },
  { id: 'settings', label: 'System settings', glyph: '⚙' },
]

const accountPage = { id: 'account' as Page, label: 'Account', glyph: '◎' }
const caregiverPages: { id: Page; label: string; glyph: string }[] = [
  { id: 'people', label: 'People', glyph: '♥' },
  { id: 'link', label: 'Link a person', glyph: '+' },
  accountPage,
]

function pagesFor(role: Role | '') {
  if (role === 'caregiver') return caregiverPages
  if (role === 'user') return [...pages, accountPage]
  return pages
}

function formatTime(value?: string) {
  if (!value) return 'Not available'
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? 'Not available' : date.toLocaleString()
}

function errorMessage(error: unknown) {
  return error instanceof Error ? error.message : 'The request could not be completed.'
}

function StatusPill({ value }: { value: string }) {
  const good = ['ok', 'ready', 'fresh', 'postgres', 'postgres-vector', 'local-text'].includes(value)
  return <span className={`status-pill ${good ? 'good' : 'warn'}`}>{value}</span>
}

function Login({ onLogin }: { onLogin: (token: string, userId: string, role?: Role | '') => void }) {
  const [token, setToken] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  async function startDevelopmentSession() {
    setBusy(true)
    setError('')
    try {
      const session = await new DashboardApi().developmentSession()
      onLogin('', session.userId, '')
    } catch (requestError) {
      setError(requestError instanceof ApiError && requestError.status === 404
        ? 'Local sign-in is disabled on this server. Use a signed access token or enable the explicit loopback development session.'
        : errorMessage(requestError))
    } finally {
      setBusy(false)
    }
  }

  async function submitToken(event: FormEvent) {
    event.preventDefault()
    const candidate = token.trim()
    if (!candidate) return
    setBusy(true)
    setError('')
    try {
      const session = await new DashboardApi(candidate).session()
      onLogin(candidate, session.userId)
    } catch (requestError) {
      setError(errorMessage(requestError))
    } finally {
      setBusy(false)
    }
  }

  return (
    <main className="login-shell">
      <section className="login-panel" aria-labelledby="login-title">
        <div className="brand-mark" aria-hidden="true"><span /></div>
        <p className="eyebrow">MMDB Vision</p>
        <h1 id="login-title">Operations console</h1>
        <p className="login-copy">
          Sign in with your MMDB Vision account. Caregivers see the people who linked them; each person controls what is shared.
        </p>
        <AccountSignIn onSignedIn={(result) => onLogin('', result.userId, result.role)} />
        {error && <p className="error-banner" role="alert">{error}</p>}
        <details className="advanced-login">
          <summary>Developer options</summary>
          <p className="security-note">Local development session: available only when the server enables development mode on this loopback address. It is not an account.</p>
          <button className="ghost-button" disabled={busy} type="button" onClick={() => void startDevelopmentSession()}>
            {busy ? 'Opening secure session…' : 'Continue on this computer'}
          </button>
          <form onSubmit={submitToken}>
            <label htmlFor="access-token">Access token</label>
            <textarea
              id="access-token"
              rows={4}
              value={token}
              onChange={(event) => setToken(event.target.value)}
              autoComplete="off"
              spellCheck={false}
              placeholder="eyJ..."
              required
            />
            <button className="ghost-button" disabled={busy} type="submit">
              {busy ? 'Verifying…' : 'Verify token'}
            </button>
          </form>
        </details>
        <p className="security-note">The browser session is HttpOnly and same-site. Passwords are stored only as salted hashes. A caregiver sees only people who approved them.</p>
      </section>
    </main>
  )
}

function Overview({ api }: { api: DashboardApi }) {
  const [system, setSystem] = useState<SystemStatus | null>(null)
  const [sessions, setSessions] = useState<LiveSession[]>([])
  const [error, setError] = useState('')

  const refresh = useCallback(async () => {
    try {
      const [nextSystem, nextSessions] = await Promise.all([api.system(), api.liveSessions()])
      setSystem(nextSystem)
      setSessions(nextSessions)
      setError('')
    } catch (requestError) {
      setError(errorMessage(requestError))
    }
  }, [api])

  useEffect(() => {
    void refresh()
    const timer = window.setInterval(() => void refresh(), 15_000)
    return () => window.clearInterval(timer)
  }, [refresh])

  const detections = sessions.flatMap((session) => session.objects ?? [])
  const warnings = detections.filter((item) => item.kind === 'hazard' || item.visualPriority === 'high')
  const perception = system?.perception
  const perceptionReady = perception?.status === 'ready'
  const hasPerceptionSamples = perceptionReady && perception.requests > 0
  const aiReadiness = aiReadinessSummary(system?.ai)

  return (
    <section aria-labelledby="overview-title">
      <div className="page-heading">
        <div><p className="eyebrow">System pulse</p><h2 id="overview-title">Overview</h2></div>
        <button className="ghost-button" onClick={() => void refresh()}>Refresh</button>
      </div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      <div className="metric-grid">
        <article className="metric-card accent"><span>Service</span><strong>{system?.status ?? 'Loading'}</strong><small>{system ? `Checked ${formatTime(system.checkedAt)}` : 'Contacting backend'}</small></article>
        <article className="metric-card"><span>Active sessions</span><strong>{system?.activeSessions ?? '—'}</strong><small>Authenticated WebRTC peers</small></article>
        <article className="metric-card"><span>Current detections</span><strong>{detections.length}</strong><small>From the user’s active sessions</small></article>
        <article className="metric-card warning"><span>Priority observations</span><strong>{warnings.length}</strong><small>High-priority or hazard-labeled</small></article>
        <article className="metric-card"><span>AI frame latency</span><strong>{hasPerceptionSamples ? `${perception.lastProcessingMs} ms` : '—'}</strong><small>{hasPerceptionSamples ? `${perception.averageProcessingMs.toFixed(1)} ms average · ${perception.recentSampleCount ? `${perception.p95ProcessingMs} ms recent p95 · ` : ''}${perception.maximumProcessingMs} ms maximum` : 'No in-process telemetry samples'}</small></article>
        <article className={`metric-card ${perceptionReady && perception.failures > 0 ? 'warning' : ''}`}><span>AI inference failures</span><strong>{perceptionReady ? `${perception.failures} / ${perception.requests}` : '—'}</strong><small>{perceptionReady ? `${(perception.failureRate * 100).toFixed(1)}% since the AI service started` : 'Telemetry unavailable'}</small></article>
      </div>
      <div className="split-grid">
        <article className="panel">
          <div className="panel-title"><h3>Service readiness</h3><span className="live-dot" /></div>
          <dl className="readiness-list">
            <div><dt>Backend</dt><dd><StatusPill value={system?.status ?? 'checking'} /></dd></div>
            <div><dt>Database</dt><dd><StatusPill value={system?.database ?? 'checking'} /></dd></div>
            <div><dt>Visual memory</dt><dd><StatusPill value={system?.memory ?? 'checking'} /></dd></div>
            <div><dt>Conversation history</dt><dd><StatusPill value={system?.conversation ?? 'checking'} /></dd></div>
            <div><dt>AI service</dt><dd><StatusPill value={String(system?.ai?.status ?? 'checking')} /></dd></div>
            <div><dt>Perception telemetry</dt><dd><StatusPill value={system?.perception?.status ?? 'checking'} /></dd></div>
          </dl>
        </article>
        <article className="panel">
          <div className="panel-title"><h3>Recent supported objects</h3><span>{detections.length} total</span></div>
          {detections.length === 0 ? <EmptyState text="No active detection data is available." /> : (
            <div className="object-cloud">
              {detections.slice(0, 12).map((item, index) => (
                <span key={`${item.name}-${index}`}><b>{item.name}</b> {Math.round(item.confidence * 100)}%</span>
              ))}
            </div>
          )}
        </article>
        <article className="panel ai-readiness-panel">
          <div className="panel-title"><h3>AI module readiness</h3><span>{aiReadiness.profile} · {aiReadiness.device}</span></div>
          {aiReadiness.items.length === 0 ? <EmptyState text="AI module details are unavailable." /> : (
            <dl className="readiness-list module-readiness-list">
              {aiReadiness.items.map((item) => (
                <div key={item.label}><dt>{item.label}</dt><dd><StatusPill value={item.status} /></dd></div>
              ))}
            </dl>
          )}
        </article>
      </div>
    </section>
  )
}

function LiveVision({ api }: { api: DashboardApi }) {
  const [sessions, setSessions] = useState<LiveSession[]>([])
  const [selected, setSelected] = useState('')
  const [frameUrl, setFrameUrl] = useState('')
  const [error, setError] = useState('')
  const objectUrl = useRef('')

  useEffect(() => {
    let active = true
    const refresh = async () => {
      try {
        const items = await api.liveSessions()
        if (!active) return
        setSessions(items)
        setSelected((current) => items.some((item) => item.sessionId === current) ? current : items[0]?.sessionId ?? '')
        setError('')
      } catch (requestError) {
        if (active) setError(errorMessage(requestError))
      }
    }
    void refresh()
    const timer = window.setInterval(() => void refresh(), 2_500)
    return () => { active = false; window.clearInterval(timer) }
  }, [api])

  useEffect(() => {
    if (!selected) {
      setFrameUrl('')
      return
    }
    const controller = new AbortController()
    let active = true
    const refreshFrame = async () => {
      try {
        const blob = await api.liveFrame(selected, controller.signal)
        if (!active) return
        const next = URL.createObjectURL(blob)
        if (objectUrl.current) URL.revokeObjectURL(objectUrl.current)
        objectUrl.current = next
        setFrameUrl(next)
      } catch (requestError) {
        if (active && !(requestError instanceof DOMException && requestError.name === 'AbortError')) {
          setFrameUrl('')
        }
      }
    }
    void refreshFrame()
    const timer = window.setInterval(() => void refreshFrame(), 1_500)
    return () => {
      active = false
      controller.abort()
      window.clearInterval(timer)
      if (objectUrl.current) URL.revokeObjectURL(objectUrl.current)
      objectUrl.current = ''
    }
  }, [api, selected])

  const session = sessions.find((item) => item.sessionId === selected)
  const freshness = observationFreshness(session?.detectionAt)
  return (
    <section aria-labelledby="live-title">
      <div className="page-heading"><div><p className="eyebrow">Consent protected</p><h2 id="live-title">Live vision</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      <div className="live-layout">
        <article className="camera-panel">
          <div className="camera-toolbar">
            <label htmlFor="session-select">Mobile session</label>
            <select id="session-select" value={selected} onChange={(event) => setSelected(event.target.value)}>
              {sessions.length === 0 && <option value="">No active session</option>}
              {sessions.map((item) => <option key={item.sessionId} value={item.sessionId}>{item.sessionId.slice(0, 8)} · {formatTime(item.startedAt)}</option>)}
            </select>
          </div>
          <div className="camera-stage">
            {frameUrl ? <img src={frameUrl} alt="Live camera view shared by the mobile user" /> : (
              <div className="camera-empty"><span>◉</span><strong>Live view unavailable</strong><p>{session?.liveViewConsent ? 'Waiting for a recent camera frame.' : 'The mobile user has not granted live-view consent.'}</p></div>
            )}
            {frameUrl && <span className="live-badge">LIVE · CONSENTED</span>}
          </div>
          <p className="privacy-caption">Frames are fetched transiently and are not persisted by this dashboard.</p>
        </article>
        <article className="panel detection-panel">
          <div className="panel-title"><h3>Detection monitor</h3><span>{session?.objects?.length ?? 0}</span></div>
          {session?.detectionAt && (
            <p className="telemetry-line">
              <StatusPill value={freshness} /> Latest frame {formatTime(session.detectionAt)} · {session.pipelineLatencyMs} ms capture-to-result · {session.aiProcessingMs} ms AI
            </p>
          )}
          {session?.groundSegmentation?.status === 'observed' && (
            <p className="privacy-caption">
              Model-labeled ground: {session.groundSegmentation.regions.map((region) => region.name).join(', ')}.
              {' '}Center-frame mask coverage {Math.round(session.groundSegmentation.centerPathCoverage * 100)}%.
              {' '}This is not a crossing-safety assessment.
            </p>
          )}
          {session?.preferences && (
            <div className="session-preferences" aria-label="Active mobile assistant preferences">
              <h4>Mobile-controlled privacy</h4>
              <dl className="settings-list">
                <div><dt>Observation memory</dt><dd>{session.preferences.memoryEnabled ? 'On' : 'Off'}</dd></div>
                <div><dt>Semantic memory</dt><dd>{session.preferences.semanticMemoryConsent ? 'Consented' : 'Off'}</dd></div>
                <div><dt>Protected snapshots</dt><dd>{session.preferences.protectedMediaConsent ? 'Consented' : 'Off'}</dd></div>
                <div><dt>Location tagging</dt><dd>{session.preferences.locationMemoryConsent ? 'Consented' : 'Off'}</dd></div>
              </dl>
              <p className="privacy-caption">These privacy choices are controlled on the phone. The console can inspect them but cannot grant consent remotely.</p>
            </div>
          )}
          {!session?.objects?.length ? <EmptyState text="No current detections for this session." /> : (
            <ul className="detection-list">
              {session.objects.map((item, index) => (
                <li key={`${item.name}-${index}`}>
                  <div><strong>{item.name}</strong><small>{item.kind ?? 'object'} · {item.spatialPosition ?? 'position unknown'}</small></div>
                  <div className="confidence"><span style={{ width: `${Math.round(item.confidence * 100)}%` }} /><b>{Math.round(item.confidence * 100)}%</b></div>
                </li>
              ))}
            </ul>
          )}
        </article>
      </div>
    </section>
  )
}

function Memories({ api }: { api: DashboardApi }) {
  const [items, setItems] = useState<MemoryItem[]>([])
  const [query, setQuery] = useState('')
  const [mode, setMode] = useState('recent')
  const [layout, setLayout] = useState<'grid' | 'list'>('grid')
  const [filter, setFilter] = useState<'all' | 'images' | 'locations'>('all')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const load = useCallback(async (search = '') => {
    setBusy(true)
    try {
      const result = await api.memories(search)
      setItems(result.items)
      setMode(result.mode)
      setError('')
    } catch (requestError) {
      setError(errorMessage(requestError))
    } finally {
      setBusy(false)
    }
  }, [api])

  useEffect(() => { void load() }, [load])

  async function search(event: FormEvent) {
    event.preventDefault()
    await load(query.trim())
  }

  async function remove(id: string) {
    if (!window.confirm('Delete this memory permanently?')) return
    try {
      await api.deleteMemory(id)
      setItems((current) => current.filter((item) => item.id !== id))
    } catch (requestError) {
      setError(errorMessage(requestError))
    }
  }

  async function removeLocation(id: string) {
    if (!window.confirm('Delete the saved location but keep this memory?')) return
    try {
      await api.deleteMemoryLocation(id)
      setItems((current) => current.map((item) => item.id === id ? {
        ...item,
        locationStatus: 'deleted',
        latitude: undefined,
        longitude: undefined,
        accuracyMeters: undefined,
        locationAcquiredAt: undefined,
      } : item))
    } catch (requestError) {
      setError(errorMessage(requestError))
    }
  }

  async function removeMedia(id: string) {
    if (!window.confirm('Delete the protected image but keep this memory?')) return
    try {
      await api.deleteMemoryMedia(id)
      setItems((current) => current.map((item) => item.id === id ? {
        ...item,
        mediaAvailable: false,
        mediaPath: undefined,
        redactionVersion: undefined,
      } : item))
    } catch (requestError) {
      setError(errorMessage(requestError))
    }
  }

  const visibleItems = items.filter((item) => {
    if (filter === 'images') return item.mediaAvailable
    if (filter === 'locations') return item.locationStatus === 'available'
    return true
  })

  return (
    <section aria-labelledby="memories-title">
      <div className="page-heading"><div><p className="eyebrow">User-isolated retrieval</p><h2 id="memories-title">Visual memories</h2></div><span className="mode-chip">{mode}</span></div>
      <form className="search-bar" onSubmit={search}>
        <label className="sr-only" htmlFor="memory-search">Search visual memories</label>
        <input id="memory-search" value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Where did I see my keys?" />
        <button className="primary-button" disabled={busy}>{busy ? 'Searching…' : 'Search'}</button>
        {query && <button type="button" className="ghost-button" onClick={() => { setQuery(''); void load() }}>Clear</button>}
      </form>
      <div className="gallery-toolbar" role="group" aria-label="Memory gallery controls">
        <label htmlFor="memory-filter">Filter</label>
        <select id="memory-filter" value={filter} onChange={(event) => setFilter(event.target.value as typeof filter)}>
          <option value="all">All memories</option>
          <option value="images">With protected images</option>
          <option value="locations">With saved locations</option>
        </select>
        <button type="button" className="ghost-button" aria-pressed={layout === 'grid'} onClick={() => setLayout('grid')}>Grid</button>
        <button type="button" className="ghost-button" aria-pressed={layout === 'list'} onClick={() => setLayout('list')}>List</button>
      </div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {visibleItems.length === 0 && !busy ? <EmptyState text="No memories match the current search and filter." /> : (
        <div className={`card-list ${layout === 'grid' ? 'memory-grid' : ''}`}>
          {visibleItems.map((item) => (
            <article className="memory-card" key={item.id}>
              {item.mediaAvailable ? <ProtectedMemoryImage api={api} item={item} /> : <div className="memory-icon" aria-hidden="true">◇</div>}
              <div className="memory-body">
                <div className="memory-meta"><span>Captured {formatTime(item.createdAt)}</span><span>Expires {formatTime(item.expiresAt)}</span><span>{item.source}</span>{item.score !== undefined && <span>{Math.round(item.score * 100)}% match</span>}</div>
                <h3>{item.summary}</h3>
                {item.extractedText && <p className="quoted-text">“{item.extractedText}”</p>}
                {item.redactionVersion && <p className="memory-privacy">Privacy processing: {item.redactionVersion}</p>}
                {item.locationStatus === 'available' && item.latitude !== undefined && item.longitude !== undefined ? (
                  <p className="memory-location">
                    Saved location: {item.latitude.toFixed(5)}, {item.longitude.toFixed(5)}
                    {item.accuracyMeters !== undefined ? ` · ±${item.accuracyMeters.toFixed(0)} m` : ''}
                    {item.locationAcquiredAt ? ` · acquired ${formatTime(item.locationAcquiredAt)}` : ''}
                  </p>
                ) : item.locationStatus === 'deleted' ? <p className="memory-location">Saved location deleted</p> : null}
                <div className="tag-row">{item.objectLabels?.map((label) => <span key={label}>{label}</span>)}</div>
              </div>
              <div className="memory-actions">
                {item.mediaAvailable && <button className="ghost-button" onClick={() => void removeMedia(item.id)} aria-label={`Delete protected image for memory: ${item.summary}`}>Delete image</button>}
                {(item.locationStatus === 'available' || item.locationStatus === 'legacy_unverified') && <button className="ghost-button" onClick={() => void removeLocation(item.id)} aria-label={`Delete saved location for memory: ${item.summary}`}>Delete location</button>}
                <button className="danger-button" onClick={() => void remove(item.id)} aria-label={`Delete memory: ${item.summary}`}>Delete memory</button>
              </div>
            </article>
          ))}
        </div>
      )}
    </section>
  )
}

function ProtectedMemoryImage({ api, item }: { api: DashboardApi; item: MemoryItem }) {
  const [url, setUrl] = useState('')
  const [viewerOpen, setViewerOpen] = useState(false)
  useEffect(() => {
    const controller = new AbortController()
    let objectUrl = ''
    void api.memoryMedia(item.id, controller.signal).then((blob) => {
      objectUrl = URL.createObjectURL(blob)
      setUrl(objectUrl)
    }).catch(() => setUrl(''))
    return () => {
      controller.abort()
      if (objectUrl) URL.revokeObjectURL(objectUrl)
    }
  }, [api, item.id])
  if (!url) return <div className="memory-icon" aria-label="Protected image unavailable">◇</div>
  const description = `Privacy-protected memory: ${item.summary}`
  return <div className="memory-image">
    <button className="memory-image-button" type="button" onClick={() => setViewerOpen(true)} aria-label={`Open protected image: ${item.summary}`}>
      <img className="memory-thumbnail" src={url} alt={description} />
    </button>
    {viewerOpen && <div className="memory-viewer-backdrop" role="presentation" onClick={() => setViewerOpen(false)}>
      <section className="memory-viewer" role="dialog" aria-modal="true" aria-label={description} onClick={(event) => event.stopPropagation()}>
        <img src={url} alt={description} />
        <p>{item.summary}</p>
        <div className="memory-viewer-actions">
          <a className="primary-button" href={url} download={`mmdb-memory-${item.id}.jpg`}>Download protected image</a>
          <button className="ghost-button" type="button" onClick={() => setViewerOpen(false)}>Close</button>
        </div>
      </section>
    </div>}
  </div>
}

function Conversations({ api }: { api: DashboardApi }) {
  const [items, setItems] = useState<ConversationTurn[]>([])
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(true)

  const load = useCallback(async () => {
    setBusy(true)
    try { setItems(await api.conversations()); setError('') }
    catch (requestError) { setError(errorMessage(requestError)) }
    finally { setBusy(false) }
  }, [api])
  useEffect(() => { void load() }, [load])

  async function clear() {
    if (!window.confirm('Permanently delete all conversation history for this user?')) return
    try { await api.clearConversations(); setItems([]) }
    catch (requestError) { setError(errorMessage(requestError)) }
  }

  return (
    <section aria-labelledby="conversation-title">
      <div className="page-heading"><div><p className="eyebrow">Grounded interactions</p><h2 id="conversation-title">Conversation history</h2></div><button className="danger-button" disabled={!items.length} onClick={() => void clear()}>Clear history</button></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {!busy && items.length === 0 ? <EmptyState text="No assistant conversations have been recorded." /> : (
        <div className="timeline">
          {items.map((item) => <article key={item.id}><div className="timeline-dot" /><div className="conversation-card"><div className="memory-meta"><span>{formatTime(item.createdAt)}</span><span>{item.language.toUpperCase()}</span><span>{item.source}</span>{item.usedCloud && <span>Cloud reasoning</span>}</div><p className="question">{item.question}</p><p className="answer">{item.answer}</p></div></article>)}
        </div>
      )}
    </section>
  )
}

function SettingsPage({ api }: { api: DashboardApi }) {
  const [settings, setSettings] = useState<Settings | null>(null)
  const [error, setError] = useState('')
  const [exporting, setExporting] = useState(false)
  const [deleting, setDeleting] = useState<'memories' | 'conversations' | ''>('')
  const [notice, setNotice] = useState('')
  useEffect(() => { void api.settings().then(setSettings).catch((requestError) => setError(errorMessage(requestError))) }, [api])

  async function exportData() {
    setExporting(true)
    try {
      const blob = await api.downloadExport()
      const url = URL.createObjectURL(blob)
      const link = document.createElement('a')
      link.href = url
      link.download = 'mmdb-vision-export.json'
      link.click()
      URL.revokeObjectURL(url)
    } catch (requestError) { setError(errorMessage(requestError)) }
    finally { setExporting(false) }
  }

  async function clearMemories() {
    if (!window.confirm('Permanently delete every visual memory, protected image, and saved location for this user?')) return
    setDeleting('memories')
    setError('')
    setNotice('')
    try {
      const result = await api.clearMemories()
      setNotice(`Deleted ${result.deleted} visual ${result.deleted === 1 ? 'memory' : 'memories'} and associated private data.`)
    } catch (requestError) { setError(errorMessage(requestError)) }
    finally { setDeleting('') }
  }

  async function clearConversations() {
    if (!window.confirm('Permanently delete all conversation history for this user?')) return
    setDeleting('conversations')
    setError('')
    setNotice('')
    try {
      const result = await api.clearConversations()
      setNotice(`Deleted ${result.deleted} conversation ${result.deleted === 1 ? 'turn' : 'turns'}.`)
    } catch (requestError) { setError(errorMessage(requestError)) }
    finally { setDeleting('') }
  }

  return (
    <section aria-labelledby="settings-title">
      <div className="page-heading"><div><p className="eyebrow">Runtime policy</p><h2 id="settings-title">System settings</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {notice && <p className="success-banner" role="status">{notice}</p>}
      <div className="settings-grid">
        <article className="panel"><h3>Memory and reasoning</h3><dl className="settings-list"><div><dt>Retention</dt><dd>{settings ? `${settings.memoryRetentionDays} days` : 'Loading'}</dd></div><div><dt>Semantic embeddings</dt><dd>{settings?.embeddingsEnabled ? `Enabled (${settings.embeddingProvider})` : 'Disabled'}</dd></div><div><dt>Cloud image questions</dt><dd>{settings?.cloudQuestionsEnabled ? 'Enabled' : 'Disabled'}</dd></div><div><dt>Structured scene analysis</dt><dd>{settings?.sceneAnalysisEnabled ? 'Enabled' : 'Disabled'}</dd></div><div><dt>Natural cloud voice</dt><dd>{settings?.naturalVoiceEnabled ? 'Configured' : 'Disabled'}</dd></div></dl></article>
        <article className="panel"><h3>Privacy contract</h3><p>Live frames require explicit consent from the connected mobile session. The dashboard does not persist fetched frames.</p><dl className="settings-list"><div><dt>Mobile consent required</dt><dd>{settings?.liveViewRequiresMobileConsent ? 'Yes' : 'No'}</dd></div><div><dt>Protected image storage</dt><dd>{settings?.protectedImagesEnabled ? 'Available with consent' : 'Disabled'}</dd></div><div><dt>Raw frames persisted</dt><dd>{settings?.rawCameraImagesPersisted ? 'Yes' : 'No'}</dd></div></dl></article>
        <article className="panel export-panel"><div><h3>Portable data export</h3><p>Download authorized memory metadata and conversation history as JSON. Camera frames and embedding vectors are excluded.</p></div><button className="primary-button" disabled={exporting} onClick={() => void exportData()}>{exporting ? 'Preparing…' : 'Download export'}</button></article>
        <article className="panel data-control-panel">
          <div><h3>Owner data controls</h3><p>Deletion is scoped to the authenticated user. Visual-memory deletion also removes protected images and saved locations. These actions cannot be undone.</p></div>
          <div className="data-control-actions">
            <button className="danger-button" disabled={deleting !== ''} onClick={() => void clearMemories()}>{deleting === 'memories' ? 'Deleting memories…' : 'Delete all visual memories'}</button>
            <button className="danger-button" disabled={deleting !== ''} onClick={() => void clearConversations()}>{deleting === 'conversations' ? 'Deleting conversations…' : 'Delete conversation history'}</button>
          </div>
        </article>
      </div>
    </section>
  )
}

function EmptyState({ text }: { text: string }) {
  return <div className="empty-state"><span aria-hidden="true">◇</span><p>{text}</p></div>
}

function Console({ token, userId, role, onLogout }: { token: string; userId: string; role: Role | ''; onLogout: () => Promise<void> }) {
  const visiblePages = pagesFor(role)
  const [page, setPage] = useState<Page>(visiblePages[0].id)
  const api = useMemo(() => new DashboardApi(token), [token])
  // Name and e-mail of the signed-in account (accounts only), instead of
  // showing a raw account id.
  const [who, setWho] = useState<{ name: string; email: string } | null>(null)
  useEffect(() => {
    if (role !== 'caregiver' && role !== 'user') return
    accountApi.account().then(({ account }) => setWho({ name: account.displayName, email: account.email })).catch(() => undefined)
  }, [role])
  return (
    <div className="app-shell">
      <aside className="sidebar">
        <div className="brand"><div className="brand-mark mini" aria-hidden="true"><span /></div><div><strong>MMDB Vision</strong><small>Secure console</small></div></div>
        <nav aria-label="Dashboard navigation">{visiblePages.map((item) => <button key={item.id} className={page === item.id ? 'active' : ''} onClick={() => setPage(item.id)}><span aria-hidden="true">{item.glyph}</span>{item.label}</button>)}</nav>
        <div className="sidebar-user"><small>{role === 'caregiver' ? 'Caregiver' : role === 'user' ? 'Signed in' : 'Development session'}</small>{who ? <><strong className="sidebar-name">{who.name}</strong><span className="sidebar-email">{who.email}</span></> : <code>{userId.slice(0, 8)}…{userId.slice(-4)}</code>}<button onClick={() => void onLogout()}>Sign out</button></div>
      </aside>
      <main className="content">
        {page === 'overview' && <Overview api={api} />}
        {page === 'live' && <LiveVision api={api} />}
        {page === 'memories' && <Memories api={api} />}
        {page === 'conversations' && <Conversations api={api} />}
        {page === 'settings' && <SettingsPage api={api} />}
        {page === 'people' && <CaregiverPeople />}
        {page === 'link' && <LinkPerson onOpenPeople={() => setPage('people')} />}
        {page === 'account' && role && <AccountPage role={role} />}
      </main>
    </div>
  )
}

export function App() {
  const [token, setToken] = useState(() => sessionStorage.getItem('mmdb.dashboard.token') ?? '')
  const [userId, setUserId] = useState('')
  const [role, setRole] = useState<Role | ''>('')
  const [checkingSession, setCheckingSession] = useState(true)

  useEffect(() => {
    let active = true
    const restore = async () => {
      const storedToken = sessionStorage.getItem('mmdb.dashboard.token') ?? ''
      try {
        const session = await new DashboardApi(storedToken).session()
        if (active) {
          setToken(storedToken)
          setUserId(session.userId)
          setRole(session.role ?? '')
        }
      } catch {
        sessionStorage.removeItem('mmdb.dashboard.token')
        if (storedToken) {
          try {
            const session = await new DashboardApi().session()
            if (active) {
              setToken('')
              setUserId(session.userId)
              setRole(session.role ?? '')
            }
          } catch {
            if (active) {
              setToken('')
              setUserId('')
            }
          }
        } else if (active) {
          setToken('')
          setUserId('')
        }
      } finally {
        if (active) setCheckingSession(false)
      }
    }
    void restore()
    return () => { active = false }
  }, [])

  function login(nextToken: string, nextUserId: string, nextRole: Role | '' = '') {
    setRole(nextRole)
    if (nextToken) sessionStorage.setItem('mmdb.dashboard.token', nextToken)
    else sessionStorage.removeItem('mmdb.dashboard.token')
    setToken(nextToken)
    setUserId(nextUserId)
  }

  async function logout() {
    try {
      await new DashboardApi(token).logout()
    } finally {
      sessionStorage.removeItem('mmdb.dashboard.token')
      sessionStorage.removeItem('mmdb.dashboard.user')
      setToken('')
      setUserId('')
      setRole('')
    }
  }

  if (checkingSession) return <main className="login-shell"><p role="status">Restoring secure session…</p></main>
  if (!userId) return <Login onLogin={login} />
  return <Console key={userId} token={token} userId={userId} role={role} onLogout={logout} />
}
