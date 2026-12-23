// Auto-generated / overridden per-session by agentc on container launch.
// Contains only non-sensitive settings; API keys and masked words stay strictly on macOS.
export interface AgentcTranslatorRuntimeConfig {
  translationEnabled?: boolean
  privacyEnabled?: boolean
  notificationsEnabled?: boolean
  notifyOnTurnComplete?: boolean
  notifyMinDurationSeconds?: number
  notifyOnQuestion?: boolean
  workspaceName?: string
  backend?: "host-bridge" | "api"
  bridgePath?: string
  modelLabel?: string
  timeoutSeconds?: number
  input_language?: "cn" | "auto" | "en" | "jp" | "fr"
  language?: "en" | "cn" | "jp" | "fr"
  claude_language?: "same-as-prompt" | "en" | "cn" | "jp" | "fr"
  output_language?: "cn" | "en" | "jp" | "fr" | "same-as-claude"
  output_mode?: "display-only" | "conversation"
  output_trigger?: "final" | "auto" | "manual"
}

export const AGENTC_RUNTIME_CONFIG: AgentcTranslatorRuntimeConfig = {
  translationEnabled: true,
  privacyEnabled: false,
  notificationsEnabled: false,
  notifyOnTurnComplete: true,
  notifyMinDurationSeconds: 15,
  notifyOnQuestion: true,
  workspaceName: "",
  backend: "host-bridge",
  bridgePath: "/usr/local/bin/agentc-translator",
  modelLabel: "Host Translator",
  timeoutSeconds: 60,
  input_language: "cn",
  language: "en",
  claude_language: "same-as-prompt",
  output_language: "cn",
  output_mode: "display-only",
  output_trigger: "final",
}
