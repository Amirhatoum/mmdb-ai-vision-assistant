export type ObservationFreshness = 'waiting' | 'fresh' | 'stale' | 'clock-skew'

const freshnessWindowMs = 10_000

export function observationFreshness(
  capturedAt?: string,
  nowMs = Date.now(),
): ObservationFreshness {
  if (!capturedAt) return 'waiting'
  const capturedMs = Date.parse(capturedAt)
  if (!Number.isFinite(capturedMs)) return 'waiting'

  const ageMs = nowMs - capturedMs
  if (ageMs < -freshnessWindowMs) return 'clock-skew'
  if (ageMs > freshnessWindowMs) return 'stale'
  return 'fresh'
}
