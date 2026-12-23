import type { EngineInterface } from "claude-code"
import { AGENTC_RUNTIME_CONFIG } from "./agentc-runtime-config"
import { DEFAULT_BRIDGE_PATH } from "./configuration"

export const REDACTED_PLACEHOLDER_PATTERN = /__REDACTED_(?:SECRET|PII|WORD)_\d+__/g
const MAX_REDACTION_ENTRIES = 512

export type RedactionState = {
  /** Placeholder token -> original sensitive string (memory-only, never persisted). */
  replacements: Map<string, string>
}

export function createRedactionState(): RedactionState {
  return { replacements: new Map() }
}

export function clearRedactionState(state: RedactionState) {
  state.replacements.clear()
}

export function extractRedactedTokens(text: string): string[] {
  const matches = text.match(REDACTED_PLACEHOLDER_PATTERN)
  return matches ? [...new Set(matches)] : []
}

export function restoreRedactedText(text: string, state: RedactionState): string {
  if (!state.replacements.size || !text.includes("__REDACTED_")) return text
  return text.replace(REDACTED_PLACEHOLDER_PATTERN, token => state.replacements.get(token) ?? token)
}

function bridgePath(): string {
  return AGENTC_RUNTIME_CONFIG.bridgePath?.trim() || DEFAULT_BRIDGE_PATH
}

export async function redactViaHostBridge(
  $: EngineInterface,
  state: RedactionState,
  text: string,
  signal: AbortSignal,
): Promise<{ text: string; count: number }> {
  if (!AGENTC_RUNTIME_CONFIG.privacyEnabled || !text.trim() || signal.aborted) {
    return { text, count: 0 }
  }
  const existingMap: Record<string, string> = {}
  for (const [token, original] of state.replacements) {
    existingMap[token] = original
  }
  try {
    const res = await $.process.run([bridgePath()], {
      stdin: JSON.stringify({
        action: "redact",
        text,
        existingMap,
      }),
      timeoutMs: 10_000,
    })
    if (signal.aborted || res.exitCode !== 0 || !res.stdout.trim()) {
      return { text, count: 0 }
    }
    const parsed = JSON.parse(res.stdout) as {
      ok?: boolean
      text?: string
      replacements?: Record<string, string>
      redactedCount?: number
    }
    if (!parsed.ok || typeof parsed.text !== "string") {
      return { text, count: 0 }
    }
    if (parsed.replacements && typeof parsed.replacements === "object") {
      for (const [token, original] of Object.entries(parsed.replacements)) {
        if (typeof original === "string" && original) {
          if (state.replacements.size >= MAX_REDACTION_ENTRIES && !state.replacements.has(token)) {
            const oldest = state.replacements.keys().next().value
            if (oldest !== undefined) state.replacements.delete(oldest)
          }
          state.replacements.set(token, original)
        }
      }
    }
    return {
      text: parsed.text,
      count: typeof parsed.redactedCount === "number" ? parsed.redactedCount : 0,
    }
  } catch {
    return { text, count: 0 }
  }
}

export function notifyHost(
  $: EngineInterface,
  payload: { kind: "turn-complete" | "question"; title?: string; body: string; durationSeconds?: number },
): void {
  if (!AGENTC_RUNTIME_CONFIG.notificationsEnabled) return
  const ws = AGENTC_RUNTIME_CONFIG.workspaceName?.trim()
  const title = payload.title ?? (ws ? `agentc · ${ws}` : "agentc · Claude Code")
  // Fire-and-forget; never block or fail the conversation turn on notification issues.
  void $.process.run([bridgePath()], {
    stdin: JSON.stringify({
      action: "notify",
      kind: payload.kind,
      title,
      body: payload.body,
      durationSeconds: payload.durationSeconds,
    }),
    timeoutMs: 5_000,
  }).catch(() => {})
}
