import { FormEvent, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { ApiError, DashboardApi } from './api'
import { AccountPage, AccountSignIn, CaregiverPeople, LinkPerson } from './Accounts'
import { accountApi, type Role } from './accountApi'
import { aiReadinessSummary } from './health'
import { applyDocumentLanguage, language, localTime, setLanguage, t, type Language } from './i18n'
import { observationFreshness } from './telemetry'
import type {
  ConversationTurn,
  LiveSession,
  MemoryItem,
  Settings,
  SystemStatus,
} from './types'

type Page = 'overview' | 'live' | 'memories' | 'conversations' | 'settings' | 'people' | 'link' | 'account'

type NavItem = { id: Page; label: string; ar: string; glyph: string }

const pages: NavItem[] = [
  { id: 'overview', label: 'Overview', ar: 'نظرة عامة', glyph: '⌁' },
  { id: 'live', label: 'Live vision', ar: 'الرؤية المباشرة', glyph: '◉' },
  { id: 'memories', label: 'Memories', ar: 'الذكريات', glyph: '◇' },
  { id: 'conversations', label: 'Conversations', ar: 'المحادثات', glyph: '◌' },
  { id: 'settings', label: 'System settings', ar: 'إعدادات النظام', glyph: '⚙' },
]

const accountPage: NavItem = { id: 'account', label: 'Account', ar: 'الحساب', glyph: '◎' }
const caregiverPages: NavItem[] = [
  { id: 'people', label: 'People', ar: 'الأشخاص', glyph: '♥' },
  { id: 'link', label: 'Link a person', ar: 'ربط شخص', glyph: '+' },
  accountPage,
]

function pagesFor(role: Role | '') {
  if (role === 'caregiver') return caregiverPages
  if (role === 'user') return [...pages, accountPage]
  return pages
}

function formatTime(value?: string) {
  if (!value) return t('Not available', 'غير متوفر')
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? t('Not available', 'غير متوفر') : localTime(date)
}

function errorMessage(error: unknown) {
  return error instanceof Error ? error.message : t('The request could not be completed.', 'ما قدرنا نكمّل الطلب.')
}

function vlmStatus(status: string) {
  return status === 'ready' ? 'Ready' : status === 'off' ? 'Off' : status === 'paused' ? 'Paused for a minute (Google limit)' : status
}

function vlmStatusArabic(status: string) {
  return status === 'ready' ? 'جاهز' : status === 'off' ? 'مطفي' : status === 'paused' ? 'متوقف دقيقة (حد Google)' : 'وصل للحد اليومي'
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
        ? t('Local sign-in is disabled on this server. Use a signed access token or enable the explicit loopback development session.', 'تسجيل الدخول المحلي متوقف على هالخادم. استعمل رمز دخول موقّع أو فعّل جلسة التطوير المحلية.')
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
        <LanguageSwitch />
        <h1 id="login-title">{t('Operations console', 'لوحة التحكم')}</h1>
        <p className="login-copy">
          {t('Sign in with your MMDB Vision account. Caregivers see the people who linked them; each person controls what is shared.', 'سجّل الدخول بحسابك على MMDB Vision. المرافق بيشوف الأشخاص اللي ربطوه، وكل شخص بيقرر شو بيشارك.')}
        </p>
        <AccountSignIn onSignedIn={(result) => onLogin('', result.userId, result.role)} />
        {error && <p className="error-banner" role="alert">{error}</p>}
        <details className="advanced-login">
          <summary>{t('Developer options', 'خيارات المطوّر')}</summary>
          <p className="security-note">{t('Local development session: available only when the server enables development mode on this loopback address. It is not an account.', 'جلسة تطوير محلية: متوفرة بس إذا الخادم مفعّل وضع التطوير على هالعنوان. هيدي مش حساب.')}</p>
          <button className="ghost-button" disabled={busy} type="button" onClick={() => void startDevelopmentSession()}>
            {busy ? t('Opening secure session…', 'عم نفتح جلسة آمنة…') : t('Continue on this computer', 'كمّل على هالكمبيوتر')}
          </button>
          <form onSubmit={submitToken}>
            <label htmlFor="access-token">{t('Access token', 'رمز الدخول')}</label>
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
              {busy ? t('Verifying…', 'عم نتحقق…') : t('Verify token', 'تحقق من الرمز')}
            </button>
          </form>
        </details>
        <p className="security-note">{t('The browser session is HttpOnly and same-site. Passwords are stored only as salted hashes. A caregiver sees only people who approved them.', 'جلسة المتصفح محمية (HttpOnly ونفس الموقع). كلمات السر محفوظة مشفّرة بس. المرافق بيشوف بس الأشخاص اللي وافقوا عليه.')}</p>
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
  const vlm = system?.visionLanguageModel

  return (
    <section aria-labelledby="overview-title">
      <div className="page-heading">
        <div><p className="eyebrow">{t('System pulse', 'حالة النظام')}</p><h2 id="overview-title">{t('Overview', 'نظرة عامة')}</h2></div>
        <button className="ghost-button" onClick={() => void refresh()}>{t('Refresh', 'تحديث')}</button>
      </div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      <div className="metric-grid">
        <article className="metric-card accent"><span>{t('Service', 'الخدمة')}</span><strong>{system?.status ?? t('Loading', 'عم يحمّل')}</strong><small>{system ? `${t('Checked', 'آخر فحص')} ${formatTime(system.checkedAt)}` : t('Contacting backend', 'عم نتصل بالخادم')}</small></article>
        <article className="metric-card"><span>{t('Active sessions', 'الجلسات الفعّالة')}</span><strong>{system?.activeSessions ?? '—'}</strong><small>{t('Authenticated WebRTC peers', 'اتصالات WebRTC موثّقة')}</small></article>
        <article className="metric-card"><span>{t('Current detections', 'الأشياء المكتشفة هلق')}</span><strong>{detections.length}</strong><small>{t('From the user’s active sessions', 'من جلسات المستخدم الفعّالة')}</small></article>
        <article className="metric-card warning"><span>{t('Priority observations', 'ملاحظات مهمة')}</span><strong>{warnings.length}</strong><small>{t('High-priority or hazard-labeled', 'أولوية عالية أو خطر')}</small></article>
        <article className="metric-card"><span>{t('AI frame latency', 'وقت تحليل الصورة')}</span><strong>{hasPerceptionSamples ? `${perception.lastProcessingMs} ms` : '—'}</strong><small>{hasPerceptionSamples ? `${perception.averageProcessingMs.toFixed(1)} ms average · ${perception.recentSampleCount ? `${perception.p95ProcessingMs} ms recent p95 · ` : ''}${perception.maximumProcessingMs} ms maximum` : t('No in-process telemetry samples', 'ما في قياسات بعد')}</small></article>
        <article className={`metric-card ${vlm && (vlm.status !== 'ready' || vlm.callsToday > vlm.dailyLimit * 0.8) ? 'warning' : ''}`}>
          <span>{t('Gemini (vision AI) today', 'Gemini (الرؤية) اليوم')}</span>
          <strong>{vlm ? `${vlm.callsToday} / ${vlm.dailyLimit}` : '—'}</strong>
          <small>{vlm ? `${t(vlmStatus(vlm.status), vlmStatusArabic(vlm.status))} · ${vlm.callsLastMin}/${vlm.minuteLimit} ${t('this minute', 'هالدقيقة')} · ${vlm.lastLatencyMs} ms${vlm.rateLimited ? ` · ${vlm.rateLimited}× ${t('rate limited', 'تجاوز الحد')}` : ''}` : t('Usage unavailable', 'الاستعمال مش متوفر')}</small>
        </article>
        <article className={`metric-card ${perceptionReady && perception.failures > 0 ? 'warning' : ''}`}><span>{t('AI inference failures', 'أخطاء التحليل')}</span><strong>{perceptionReady ? `${perception.failures} / ${perception.requests}` : '—'}</strong><small>{perceptionReady ? `${(perception.failureRate * 100).toFixed(1)}% ${t('since the AI service started', 'من وقت ما اشتغلت الخدمة')}` : t('Telemetry unavailable', 'القياسات مش متوفرة')}</small></article>
      </div>
      <div className="split-grid">
        <article className="panel">
          <div className="panel-title"><h3>{t('Service readiness', 'جاهزية الخدمات')}</h3><span className="live-dot" /></div>
          <dl className="readiness-list">
            <div><dt>{t('Backend', 'الخادم')}</dt><dd><StatusPill value={system?.status ?? 'checking'} /></dd></div>
            <div><dt>{t('Database', 'قاعدة البيانات')}</dt><dd><StatusPill value={system?.database ?? 'checking'} /></dd></div>
            <div><dt>{t('Visual memory', 'الذاكرة البصرية')}</dt><dd><StatusPill value={system?.memory ?? 'checking'} /></dd></div>
            <div><dt>{t('Conversation history', 'سجل المحادثات')}</dt><dd><StatusPill value={system?.conversation ?? 'checking'} /></dd></div>
            <div><dt>{t('AI service', 'خدمة الذكاء الاصطناعي')}</dt><dd><StatusPill value={String(system?.ai?.status ?? 'checking')} /></dd></div>
            <div><dt>{t('Perception telemetry', 'قياسات الرؤية')}</dt><dd><StatusPill value={system?.perception?.status ?? 'checking'} /></dd></div>
          </dl>
        </article>
        <article className="panel">
          <div className="panel-title"><h3>{t('Recent supported objects', 'آخر الأشياء المكتشفة')}</h3><span>{detections.length} {t('total', 'بالمجموع')}</span></div>
          {detections.length === 0 ? <EmptyState text={t('No active detection data is available.', 'ما في أشياء مكتشفة هلق.')} /> : (
            <div className="object-cloud">
              {detections.slice(0, 12).map((item, index) => (
                <span key={`${item.name}-${index}`}><b>{item.name}</b> {Math.round(item.confidence * 100)}%</span>
              ))}
            </div>
          )}
        </article>
        <article className="panel ai-readiness-panel">
          <div className="panel-title"><h3>{t('AI module readiness', 'جاهزية نماذج الذكاء الاصطناعي')}</h3><span>{aiReadiness.profile} · {aiReadiness.device}</span></div>
          {aiReadiness.items.length === 0 ? <EmptyState text={t('AI module details are unavailable.', 'تفاصيل النماذج مش متوفرة.')} /> : (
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
      <div className="page-heading"><div><p className="eyebrow">{t('Consent protected', 'بموافقة المستخدم')}</p><h2 id="live-title">{t('Live vision', 'الرؤية المباشرة')}</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      <div className="live-layout">
        <article className="camera-panel">
          <div className="camera-toolbar">
            <label htmlFor="session-select">{t('Mobile session', 'جلسة التلفون')}</label>
            <select id="session-select" value={selected} onChange={(event) => setSelected(event.target.value)}>
              {sessions.length === 0 && <option value="">{t('No active session', 'ما في جلسة فعّالة')}</option>}
              {sessions.map((item) => <option key={item.sessionId} value={item.sessionId}>{item.sessionId.slice(0, 8)} · {formatTime(item.startedAt)}</option>)}
            </select>
          </div>
          <div className="camera-stage">
            {frameUrl ? <img src={frameUrl} alt={t('Live camera view shared by the mobile user', 'صورة الكاميرا المباشرة من تلفون المستخدم')} /> : (
              <div className="camera-empty"><span>◉</span><strong>{t('Live view unavailable', 'البث المباشر مش متوفر')}</strong><p>{session?.liveViewConsent ? t('Waiting for a recent camera frame.', 'عم ننطر صورة جديدة من الكاميرا.') : t('The mobile user has not granted live-view consent.', 'المستخدم ما وافق على البث المباشر.')}</p></div>
            )}
            {frameUrl && <span className="live-badge">{t('LIVE · CONSENTED', 'مباشر · بموافقة')}</span>}
          </div>
          <p className="privacy-caption">{t('Frames are fetched transiently and are not persisted by this dashboard.', 'الصور بتنعرض بس وما بتنحفظ بهاللوحة.')}</p>
        </article>
        <article className="panel detection-panel">
          <div className="panel-title"><h3>{t('Detection monitor', 'مراقبة الاكتشاف')}</h3><span>{session?.objects?.length ?? 0}</span></div>
          {session?.detectionAt && (
            <p className="telemetry-line">
              <StatusPill value={freshness} /> {t('Latest frame', 'آخر صورة')} {formatTime(session.detectionAt)} · {session.pipelineLatencyMs} ms {t('capture-to-result', 'من التصوير للنتيجة')} · {session.aiProcessingMs} ms AI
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
            <div className="session-preferences" aria-label={t('Active mobile assistant preferences', 'إعدادات المساعد على التلفون')}>
              <h4>{t('Mobile-controlled privacy', 'الخصوصية (بتتحكم فيها من التلفون)')}</h4>
              <dl className="settings-list">
                <div><dt>{t('Observation memory', 'ذاكرة المشاهدات')}</dt><dd>{session.preferences.memoryEnabled ? t('On', 'شغّالة') : t('Off', 'مطفية')}</dd></div>
                <div><dt>{t('Semantic memory', 'البحث بالمعنى')}</dt><dd>{session.preferences.semanticMemoryConsent ? t('Consented', 'موافق') : t('Off', 'مطفية')}</dd></div>
                <div><dt>{t('Protected snapshots', 'صور محمية')}</dt><dd>{session.preferences.protectedMediaConsent ? t('Consented', 'موافق') : t('Off', 'مطفية')}</dd></div>
                <div><dt>{t('Location tagging', 'حفظ الموقع')}</dt><dd>{session.preferences.locationMemoryConsent ? t('Consented', 'موافق') : t('Off', 'مطفية')}</dd></div>
              </dl>
              <p className="privacy-caption">{t('These privacy choices are controlled on the phone. The console can inspect them but cannot grant consent remotely.', 'هالخيارات بتتغيّر من التلفون بس. اللوحة بتعرضها بس ما فيها توافق عن بعد.')}</p>
            </div>
          )}
          {!session?.objects?.length ? <EmptyState text={t('No current detections for this session.', 'ما في أشياء مكتشفة بهالجلسة هلق.')} /> : (
            <ul className="detection-list">
              {session.objects.map((item, index) => (
                <li key={`${item.name}-${index}`}>
                  <div><strong>{item.name}</strong><small>{item.kind ?? t('object', 'شي')} · {item.spatialPosition ?? t('position unknown', 'المكان مش معروف')}</small></div>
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
    if (!window.confirm(t('Delete this memory permanently?', 'تمسح هالذكرى نهائياً؟'))) return
    try {
      await api.deleteMemory(id)
      setItems((current) => current.filter((item) => item.id !== id))
    } catch (requestError) {
      setError(errorMessage(requestError))
    }
  }

  async function removeLocation(id: string) {
    if (!window.confirm(t('Delete the saved location but keep this memory?', 'تمسح الموقع وتخلّي الذكرى؟'))) return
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
    if (!window.confirm(t('Delete the protected image but keep this memory?', 'تمسح الصورة وتخلّي الذكرى؟'))) return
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
      <div className="page-heading"><div><p className="eyebrow">{t('Only your own memories', 'ذكرياتك إنت بس')}</p><h2 id="memories-title">{t('Visual memories', 'الذكريات البصرية')}</h2></div><span className="mode-chip">{mode}</span></div>
      <form className="search-bar" onSubmit={search}>
        <label className="sr-only" htmlFor="memory-search">{t('Search visual memories', 'دوّر بالذكريات')}</label>
        <input id="memory-search" value={query} onChange={(event) => setQuery(event.target.value)} placeholder={t('Where did I see my keys?', 'وين شفت مفاتيحي؟')} />
        <button className="primary-button" disabled={busy}>{busy ? t('Searching…', 'عم دوّر…') : t('Search', 'دوّر')}</button>
        {query && <button type="button" className="ghost-button" onClick={() => { setQuery(''); void load() }}>{t('Clear', 'امسح')}</button>}
      </form>
      <div className="gallery-toolbar" role="group" aria-label={t('Memory gallery controls', 'أدوات عرض الذكريات')}>
        <label htmlFor="memory-filter">{t('Filter', 'فلتر')}</label>
        <select id="memory-filter" value={filter} onChange={(event) => setFilter(event.target.value as typeof filter)}>
          <option value="all">{t('All memories', 'كل الذكريات')}</option>
          <option value="images">{t('With protected images', 'مع صور')}</option>
          <option value="locations">{t('With saved locations', 'مع موقع')}</option>
        </select>
        <button type="button" className="ghost-button" aria-pressed={layout === 'grid'} onClick={() => setLayout('grid')}>{t('Grid', 'شبكة')}</button>
        <button type="button" className="ghost-button" aria-pressed={layout === 'list'} onClick={() => setLayout('list')}>{t('List', 'قائمة')}</button>
      </div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {visibleItems.length === 0 && !busy ? <EmptyState text={t('No memories match the current search and filter.', 'ما في ذكريات بتطابق البحث.')} /> : (
        <div className={`card-list ${layout === 'grid' ? 'memory-grid' : ''}`}>
          {visibleItems.map((item) => (
            <article className="memory-card" key={item.id}>
              {item.mediaAvailable ? <ProtectedMemoryImage api={api} item={item} /> : <div className="memory-icon" aria-hidden="true">◇</div>}
              <div className="memory-body">
                <div className="memory-meta"><span>{t('Captured', 'انحفظت')} {formatTime(item.createdAt)}</span><span>{t('Expires', 'بتنمحى')} {formatTime(item.expiresAt)}</span><span>{item.source}</span>{item.score !== undefined && <span>{Math.round(item.score * 100)}% {t('match', 'تطابق')}</span>}</div>
                <h3>{memoryText(item)}</h3>
                {item.extractedText && <p className="quoted-text">“{item.extractedText}”</p>}
                {item.redactionVersion && <p className="memory-privacy">{t('Faces blurred', 'الوجوه مغبّشة')}: {item.redactionVersion}</p>}
                {item.locationStatus === 'available' && item.latitude !== undefined && item.longitude !== undefined ? (
                  <p className="memory-location">
                    {t('Saved location', 'الموقع المحفوظ')}: {item.latitude.toFixed(5)}, {item.longitude.toFixed(5)}
                    {item.accuracyMeters !== undefined ? ` · ±${item.accuracyMeters.toFixed(0)} m` : ''}
                    {item.locationAcquiredAt ? ` · ${t('acquired', 'انحفظ')} ${formatTime(item.locationAcquiredAt)}` : ''}
                  </p>
                ) : item.locationStatus === 'deleted' ? <p className="memory-location">{t('Saved location deleted', 'الموقع انمسح')}</p> : null}
                <div className="tag-row">{item.objectLabels?.map((label) => <span key={label}>{label}</span>)}</div>
              </div>
              <div className="memory-actions">
                {item.mediaAvailable && <button className="ghost-button" onClick={() => void removeMedia(item.id)} aria-label={`${t('Delete protected image for memory', 'امسح صورة الذكرى')}: ${memoryText(item)}`}>{t('Delete image', 'امسح الصورة')}</button>}
                {(item.locationStatus === 'available' || item.locationStatus === 'legacy_unverified') && <button className="ghost-button" onClick={() => void removeLocation(item.id)} aria-label={`${t('Delete saved location for memory', 'امسح موقع الذكرى')}: ${memoryText(item)}`}>{t('Delete location', 'امسح الموقع')}</button>}
                <button className="danger-button" onClick={() => void remove(item.id)} aria-label={`${t('Delete memory', 'امسح الذكرى')}: ${memoryText(item)}`}>{t('Delete memory', 'امسح الذكرى')}</button>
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
  if (!url) return <div className="memory-icon" aria-label={t('Protected image unavailable', 'الصورة مش متوفرة')}>◇</div>
  const description = `${t('Privacy-protected memory', 'ذكرى محمية')}: ${memoryText(item)}`
  return <div className="memory-image">
    <button className="memory-image-button" type="button" onClick={() => setViewerOpen(true)} aria-label={`${t('Open protected image', 'افتح الصورة')}: ${memoryText(item)}`}>
      <img className="memory-thumbnail" src={url} alt={description} />
    </button>
    {viewerOpen && <div className="memory-viewer-backdrop" role="presentation" onClick={() => setViewerOpen(false)}>
      <section className="memory-viewer" role="dialog" aria-modal="true" aria-label={description} onClick={(event) => event.stopPropagation()}>
        <img src={url} alt={description} />
        <p>{memoryText(item)}</p>
        <div className="memory-viewer-actions">
          <a className="primary-button" href={url} download={`mmdb-memory-${item.id}.jpg`}>{t('Download protected image', 'نزّل الصورة')}</a>
          <button className="ghost-button" type="button" onClick={() => setViewerOpen(false)}>{t('Close', 'سكّر')}</button>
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
    if (!window.confirm(t('Permanently delete all conversation history for this user?', 'تمسح كل سجل المحادثات نهائياً؟'))) return
    try { await api.clearConversations(); setItems([]) }
    catch (requestError) { setError(errorMessage(requestError)) }
  }

  return (
    <section aria-labelledby="conversation-title">
      <div className="page-heading"><div><p className="eyebrow">{t('What was asked and answered', 'شو انسأل وشو انجاوب')}</p><h2 id="conversation-title">{t('Conversation history', 'سجل المحادثات')}</h2></div><button className="danger-button" disabled={!items.length} onClick={() => void clear()}>{t('Clear history', 'امسح السجل')}</button></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {!busy && items.length === 0 ? <EmptyState text={t('No assistant conversations have been recorded.', 'ما في محادثات محفوظة.')} /> : (
        <div className="timeline">
          {items.map((item) => <article key={item.id}><div className="timeline-dot" /><div className="conversation-card"><div className="memory-meta"><span>{formatTime(item.createdAt)}</span><span>{item.language.toUpperCase()}</span><span>{item.source}</span>{item.usedCloud && <span>{t('Cloud reasoning', 'تحليل سحابي')}</span>}</div><p className="question">{item.question}</p><p className="answer">{item.answer}</p></div></article>)}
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
    if (!window.confirm(t('Permanently delete every visual memory, protected image, and saved location for this user?', 'تمسح كل الذكريات والصور والمواقع نهائياً؟'))) return
    setDeleting('memories')
    setError('')
    setNotice('')
    try {
      const result = await api.clearMemories()
      setNotice(t(`Deleted ${result.deleted} visual ${result.deleted === 1 ? 'memory' : 'memories'} and associated private data.`, `انمسحت ${result.deleted} ذكرى مع بياناتها.`))
    } catch (requestError) { setError(errorMessage(requestError)) }
    finally { setDeleting('') }
  }

  async function clearConversations() {
    if (!window.confirm(t('Permanently delete all conversation history for this user?', 'تمسح كل سجل المحادثات نهائياً؟'))) return
    setDeleting('conversations')
    setError('')
    setNotice('')
    try {
      const result = await api.clearConversations()
      setNotice(t(`Deleted ${result.deleted} conversation ${result.deleted === 1 ? 'turn' : 'turns'}.`, `انمسحت ${result.deleted} محادثة.`))
    } catch (requestError) { setError(errorMessage(requestError)) }
    finally { setDeleting('') }
  }

  return (
    <section aria-labelledby="settings-title">
      <div className="page-heading"><div><p className="eyebrow">{t('Runtime policy', 'سياسة التشغيل')}</p><h2 id="settings-title">{t('System settings', 'إعدادات النظام')}</h2></div></div>
      {error && <p className="error-banner" role="alert">{error}</p>}
      {notice && <p className="success-banner" role="status">{notice}</p>}
      <div className="settings-grid">
        <article className="panel"><h3>{t('Memory and reasoning', 'الذاكرة والتحليل')}</h3><dl className="settings-list"><div><dt>{t('Retention', 'مدة الحفظ')}</dt><dd>{settings ? `${settings.memoryRetentionDays} ${t('days', 'يوم')}` : t('Loading', 'عم يحمّل')}</dd></div><div><dt>{t('Semantic embeddings', 'البحث بالمعنى')}</dt><dd>{settings?.embeddingsEnabled ? `${t('Enabled', 'مفعّل')} (${settings.embeddingProvider})` : t('Disabled', 'متوقف')}</dd></div><div><dt>{t('Cloud image questions', 'أسئلة الصور السحابية')}</dt><dd>{settings?.cloudQuestionsEnabled ? t('Enabled', 'مفعّل') : t('Disabled', 'متوقف')}</dd></div><div><dt>{t('Structured scene analysis', 'تحليل المشهد')}</dt><dd>{settings?.sceneAnalysisEnabled ? t('Enabled', 'مفعّل') : t('Disabled', 'متوقف')}</dd></div><div><dt>{t('Natural cloud voice', 'الصوت الطبيعي')}</dt><dd>{settings?.naturalVoiceEnabled ? t('Configured', 'مضبوط') : t('Disabled', 'متوقف')}</dd></div></dl></article>
        <article className="panel"><h3>{t('Privacy contract', 'الخصوصية')}</h3><p>{t('Live frames require explicit consent from the connected mobile session. The dashboard does not persist fetched frames.', 'البث المباشر بدو موافقة واضحة من التلفون. اللوحة ما بتحفظ الصور.')}</p><dl className="settings-list"><div><dt>{t('Mobile consent required', 'لازم موافقة التلفون')}</dt><dd>{settings?.liveViewRequiresMobileConsent ? t('Yes', 'إيه') : t('No', 'لأ')}</dd></div><div><dt>{t('Protected image storage', 'حفظ الصور المحمية')}</dt><dd>{settings?.protectedImagesEnabled ? t('Available with consent', 'متوفر بالموافقة') : t('Disabled', 'متوقف')}</dd></div><div><dt>{t('Raw frames persisted', 'حفظ الصور الأصلية')}</dt><dd>{settings?.rawCameraImagesPersisted ? t('Yes', 'إيه') : t('No', 'لأ')}</dd></div></dl></article>
        <article className="panel export-panel"><div><h3>{t('Portable data export', 'تصدير البيانات')}</h3><p>{t('Download authorized memory metadata and conversation history as JSON. Camera frames and embedding vectors are excluded.', 'نزّل الذكريات وسجل المحادثات بملف JSON. صور الكاميرا مش مشمولة.')}</p></div><button className="primary-button" disabled={exporting} onClick={() => void exportData()}>{exporting ? t('Preparing…', 'عم نجهّز…') : t('Download export', 'نزّل الملف')}</button></article>
        <article className="panel data-control-panel">
          <div><h3>{t('Owner data controls', 'التحكم ببياناتك')}</h3><p>{t('Deletion is scoped to the authenticated user. Visual-memory deletion also removes protected images and saved locations. These actions cannot be undone.', 'المسح بيشمل حسابك بس. مسح الذكريات بيمسح الصور والمواقع كمان. ما فيك ترجّعها.')}</p></div>
          <div className="data-control-actions">
            <button className="danger-button" disabled={deleting !== ''} onClick={() => void clearMemories()}>{deleting === 'memories' ? t('Deleting memories…', 'عم نمسح…') : t('Delete all visual memories', 'امسح كل الذكريات')}</button>
            <button className="danger-button" disabled={deleting !== ''} onClick={() => void clearConversations()}>{deleting === 'conversations' ? t('Deleting conversations…', 'عم نمسح…') : t('Delete conversation history', 'امسح سجل المحادثات')}</button>
          </div>
        </article>
      </div>
    </section>
  )
}

/** The memory's description in the dashboard language. */
function memoryText(item: MemoryItem) {
  return t(item.summary, item.summaryAr ?? item.summary)
}

/** English / العربية, the same switch on the sign-in page and the sidebar. */
export function LanguageSwitch({ onChange }: { onChange?: (next: Language) => void }) {
  const [, setShown] = useState(language())
  function choose(next: Language) {
    setLanguage(next)
    setShown(next)
    onChange?.(next)
    window.dispatchEvent(new Event('mmdb-language'))
  }
  return (
    <div className="language-switch" role="group" aria-label="Language / اللغة">
      <button type="button" aria-pressed={language() === 'en'} onClick={() => choose('en')}>English</button>
      <button type="button" aria-pressed={language() === 'ar'} onClick={() => choose('ar')} lang="ar">العربية</button>
    </div>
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
        <div className="brand"><div className="brand-mark mini" aria-hidden="true"><span /></div><div><strong>MMDB Vision</strong><small>{role === 'caregiver' ? t('Caregiver console', 'لوحة المرافق') : t('Secure console', 'لوحة آمنة')}</small></div></div>
        <nav aria-label={t('Dashboard navigation', 'التنقل')}>{visiblePages.map((item) => <button key={item.id} className={page === item.id ? 'active' : ''} aria-current={page === item.id ? 'page' : undefined} onClick={() => setPage(item.id)}><span aria-hidden="true">{item.glyph}</span>{t(item.label, item.ar)}</button>)}</nav>
        <LanguageSwitch />
        <div className="sidebar-user"><small>{role === 'caregiver' ? t('Caregiver', 'مرافق') : role === 'user' ? t('Signed in', 'مسجّل الدخول') : t('Development session', 'جلسة تطوير')}</small>{who ? <><strong className="sidebar-name">{who.name}</strong><span className="sidebar-email">{who.email}</span></> : <code>{userId.slice(0, 8)}…{userId.slice(-4)}</code>}<button onClick={() => void onLogout()}>{t('Sign out', 'تسجيل الخروج')}</button></div>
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
  const [, setShownLanguage] = useState(language())

  useEffect(() => {
    applyDocumentLanguage()
    const changed = () => setShownLanguage(language())
    window.addEventListener('mmdb-language', changed)
    return () => window.removeEventListener('mmdb-language', changed)
  }, [])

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

  if (checkingSession) return <main className="login-shell"><p role="status">{t('Restoring secure session…', 'عم نرجّع الجلسة…')}</p></main>
  if (!userId) return <Login onLogin={login} />
  return <Console key={userId} token={token} userId={userId} role={role} onLogout={logout} />
}
