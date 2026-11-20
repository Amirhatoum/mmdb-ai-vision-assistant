import { expect, it } from 'vitest'
import { observationFreshness } from './telemetry'

const now = Date.parse('2026-11-20T12:00:00Z')

it('classifies live-session detection freshness conservatively', () => {
  expect(observationFreshness(undefined, now)).toBe('waiting')
  expect(observationFreshness('not-a-timestamp', now)).toBe('waiting')
  expect(observationFreshness('2026-11-20T11:59:52Z', now)).toBe('fresh')
  expect(observationFreshness('2026-11-20T11:59:49Z', now)).toBe('stale')
  expect(observationFreshness('2026-11-20T12:00:11Z', now)).toBe(
    'clock-skew',
  )
})
