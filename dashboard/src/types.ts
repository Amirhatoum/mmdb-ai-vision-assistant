export type Detection = {
  name: string
  kind?: string
  confidence: number
  spatialPosition?: string
  relativeProximity?: string
  visualPriority?: string
}

export type GroundSegmentation = {
  status: 'observed' | 'no-supported-surface'
  source: string
  centerPathCoverage: number
  regions: Array<{
    name: string
    confidence: number
    coverage: number
    centerCoverage: number
  }>
}

export type SystemStatus = {
  status: string
  database: string
  memory: string
  conversation: string
  ai: Record<string, unknown>
  perception: {
    status: string
    requests: number
    failures: number
    failureRate: number
    averageProcessingMs: number
    lastProcessingMs: number
    maximumProcessingMs: number
    recentSampleCount: number
    p95ProcessingMs: number
  }
  activeSessions: number
  /** Gemini usage against the backend's guard limits. */
  visionLanguageModel?: {
    status: string
    callsToday: number
    dailyLimit: number
    callsLastMin: number
    minuteLimit: number
    failuresToday: number
    rateLimited: number
    lastLatencyMs: number
    lastError?: string
  }
  checkedAt: string
}

export type LiveSession = {
  sessionId: string
  startedAt: string
  frameCapturedAt?: string
  detectionAt?: string
  detectionProcessedAt?: string
  aiProcessingMs: number
  pipelineLatencyMs: number
  liveViewConsent: boolean
  preferences: {
    memoryEnabled: boolean
    semanticMemoryConsent: boolean
    protectedMediaConsent: boolean
    locationMemoryConsent: boolean
  }
  objects: Detection[]
  groundSegmentation?: GroundSegmentation
}

export type MemoryItem = {
  id: string
  createdAt: string
  expiresAt: string
  summary: string
  /** Arabic form of [summary] when the backend could build one. */
  summaryAr?: string
  objectLabels: string[]
  extractedText?: string
  sceneDescription?: string
  source: string
  embeddingModel?: string
  score?: number
  mediaAvailable?: boolean
  mediaPath?: string
  redactionVersion?: string
  locationStatus: 'not_requested' | 'unavailable' | 'available' | 'deleted' | 'legacy_unverified'
  latitude?: number
  longitude?: number
  accuracyMeters?: number
  locationAcquiredAt?: string
}

export type ConversationTurn = {
  id: string
  createdAt: string
  question: string
  answer: string
  language: 'en' | 'ar'
  source: string
  usedCloud: boolean
  capturedAt?: string
}

export type Settings = {
  memoryRetentionDays: number
  embeddingsEnabled: boolean
  embeddingProvider: 'local' | 'gemini'
  cloudQuestionsEnabled: boolean
  sceneAnalysisEnabled: boolean
  liveViewRequiresMobileConsent: boolean
  rawCameraImagesPersisted: boolean
  protectedImagesEnabled: boolean
  naturalVoiceEnabled: boolean
}
