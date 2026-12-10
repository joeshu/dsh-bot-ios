const REASONING_OUTPUT_BUDGET = Object.freeze({
  low: 8_192,
  medium: 12_288,
  high: 16_384,
})

/**
 * Normalize iOS' three-level control to the DeepSeek Messages adapter's
 * supported values and bound the combined reasoning/final output budget.
 * The adapter otherwise defaults to its most expensive reasoning level.
 */
export function deepSeekRequestPolicy({ officialEndpoint, model, effort }) {
  const normalizedEffort = ['low', 'medium', 'high'].includes(effort) ? effort : 'medium'
  const isThinkingModel = model === 'deepseek-flash-thinking' || model === 'deepseek-v4-pro'
  if (officialEndpoint && !isThinkingModel) return { reasoningEffort: 'off', maxTokens: REASONING_OUTPUT_BUDGET.low }
  return {
    reasoningEffort: normalizedEffort === 'high' ? 'high' : 'low',
    maxTokens: REASONING_OUTPUT_BUDGET[normalizedEffort],
  }
}
