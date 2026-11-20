export type AIReadinessItem = {
  label: string
  status: string
}

export type AIReadinessSummary = {
  profile: string
  device: string
  items: AIReadinessItem[]
}

function record(value: unknown): Record<string, unknown> | null {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) {
    return null
  }
  return value as Record<string, unknown>
}

function boundedStatus(value: unknown) {
  return typeof value === 'string' && value.length > 0 && value.length <= 40
    ? value
    : 'unknown'
}

export function aiReadinessSummary(
  ai: Record<string, unknown> | undefined,
): AIReadinessSummary {
  const components = record(ai?.components)
  const perception = record(components?.perception)
  const models = record(perception?.models)
  const items: AIReadinessItem[] = []

  const modelRoles: Array<[string, string]> = [
    ['general', 'General detector'],
    ['hazard', 'Pothole specialist'],
    ['traffic-sign', 'Traffic-sign specialist'],
    ['ground-segmentation', 'Ground segmentation'],
  ]
  for (const [role, label] of modelRoles) {
    const model = record(models?.[role])
    if (model) items.push({ label, status: boundedStatus(model.status) })
  }

  const depth = record(perception?.depth)
  if (depth) items.push({ label: 'Relative depth', status: boundedStatus(depth.status) })

  const componentRoles: Array<[string, string]> = [
    ['ocr', 'OCR'],
    ['speechRecognition', 'Speech recognition'],
    ['objectSearch', 'Object search'],
    ['questionAnswering', 'Question answering'],
    ['embeddings', 'Semantic embeddings'],
  ]
  for (const [role, label] of componentRoles) {
    const component = record(components?.[role])
    if (component) {
      items.push({ label, status: boundedStatus(component.status) })
    }
  }

  return {
    profile: boundedStatus(perception?.profile),
    device: boundedStatus(perception?.device),
    items,
  }
}
