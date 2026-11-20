import { expect, it } from 'vitest'
import { aiReadinessSummary } from './health'

it('extracts only allowlisted bounded AI readiness fields', () => {
  const summary = aiReadinessSummary({
    components: {
      perception: {
        profile: 'balanced',
        device: 'cpu',
        models: {
          general: { status: 'ready' },
          hazard: { status: 'configured' },
          attackerControlled: { status: 'ready' },
        },
        depth: { status: 'ready' },
      },
      ocr: { status: 'ready' },
      speechRecognition: { status: 'disabled' },
    },
  })

  expect(summary.profile).toBe('balanced')
  expect(summary.device).toBe('cpu')
  expect(summary.items).toEqual([
    { label: 'General detector', status: 'ready' },
    { label: 'Pothole specialist', status: 'configured' },
    { label: 'Relative depth', status: 'ready' },
    { label: 'OCR', status: 'ready' },
    { label: 'Speech recognition', status: 'disabled' },
  ])
})

it('degrades malformed health payloads without rendering arbitrary data', () => {
  expect(aiReadinessSummary(undefined)).toEqual({
    profile: 'unknown',
    device: 'unknown',
    items: [],
  })
  expect(
    aiReadinessSummary({ components: ['not', 'a', 'record'] }),
  ).toEqual({ profile: 'unknown', device: 'unknown', items: [] })
})
