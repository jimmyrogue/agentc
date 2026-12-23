// Auto-generated / overridden per-session by agentc on container launch.
// Contains only non-sensitive language, display, and bridge settings; API keys remain on macOS.
export interface AgentcTranslatorRuntimeConfig {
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
