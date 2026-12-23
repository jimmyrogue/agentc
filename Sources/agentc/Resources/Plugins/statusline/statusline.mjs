#!/usr/bin/env bun
// Built-in agentc Claude Code status line (zero external dependencies).
// Renders a crisp two-line plain-text summary:
//   ✻ READY │ Opus 5.5 (Medium) │ ⎇ develop* │ AUTO │ US │ $0.42
//   CTX ━━━━──── 49% (236k/1M) │ 5h 58% left ↻2h52m │ 7d 90% left ↻5d22h

import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import crypto from "node:crypto"
import { spawnSync, spawn } from "node:child_process"

const SEP = " │ "

function loadConfig() {
  const defaults = {
    showModel: true,
    showGit: true,
    showContext: true,
    showRateLimits: true,
    showCost: true,
    showRegion: true,
    regionCode: "",
  }
  try {
    const cfgPath = path.join(path.dirname(decodeURIComponent(new URL(import.meta.url).pathname)), "config.json")
    const parsed = JSON.parse(fs.readFileSync(cfgPath, "utf8"))
    return { ...defaults, ...parsed }
  } catch {
    return defaults
  }
}

function joinParts(parts) {
  return parts.filter(Boolean).join(SEP)
}

function compactNumber(raw) {
  const n = Number(raw)
  if (!Number.isFinite(n) || n < 0) return ""
  if (n >= 1_000_000) {
    const v = n / 1_000_000
    return v >= 100 || Number.isInteger(v) ? `${Math.round(v)}M` : `${v.toFixed(1)}M`
  }
  if (n >= 1_000) {
    const v = n / 1_000
    return v >= 100 || Number.isInteger(v) ? `${Math.round(v)}k` : `${v.toFixed(1)}k`
  }
  return `${Math.round(n)}`
}

function untilReset(epochRaw) {
  const epoch = Number(epochRaw)
  if (!Number.isFinite(epoch) || epoch <= 0) return ""
  const nowSec = Math.floor(Date.now() / 1000)
  const left = Math.max(0, Math.floor(epoch) - nowSec)
  const d = Math.floor(left / 86400)
  const h = Math.floor((left % 86400) / 3600)
  const m = Math.floor((left % 3600) / 60)
  if (d > 0) return `${d}d${h}h`
  if (h > 0) return `${h}h${m}m`
  return `${m}m`
}

function capitalize(str) {
  if (!str) return ""
  return str.charAt(0).toUpperCase() + str.slice(1)
}

function inferTranscriptInfo(transcriptPath) {
  let state = ""
  let mode = ""
  if (!transcriptPath) return { state, mode }
  try {
    const stat = fs.statSync(transcriptPath)
    const readSize = Math.min(stat.size, 65536)
    const fd = fs.openSync(transcriptPath, "r")
    const buf = Buffer.alloc(readSize)
    fs.readSync(fd, buf, 0, readSize, stat.size - readSize)
    fs.closeSync(fd)
    const lines = buf.toString("utf8").split("\n")
    for (let i = lines.length - 1; i >= 0; i--) {
      const line = lines[i]?.trim()
      if (!line) continue
      let entry
      try {
        entry = JSON.parse(line)
      } catch {
        continue
      }
      if (!mode && entry?.type === "permission-mode" && typeof entry.permissionMode === "string") {
        const pm = entry.permissionMode
        if (pm === "default") mode = "DEFAULT"
        else if (pm === "acceptEdits") mode = "ACCEPT EDITS"
        else if (pm === "bypassPermissions") mode = "BYPASS"
        else mode = pm.toUpperCase()
      }
      if (!state) {
        if (entry?.type === "system" && entry?.subtype === "turn_duration") {
          state = "✻ READY"
        } else if (entry?.type === "assistant") {
          const content = entry?.message?.content
          const last = Array.isArray(content) && content.length > 0 ? content[content.length - 1] : { type: "text" }
          if (last?.type === "tool_use") {
            state = `✻ ${String(last.name || "TOOL").toUpperCase()}`
          } else if (last?.type === "thinking") {
            state = "✻ THINKING"
          } else if (entry?.message?.stop_reason === "end_turn") {
            state = "✻ READY"
          } else {
            state = "✻ WRITING"
          }
        } else if (entry?.type === "user" || entry?.type === "call-started" || entry?.type === "api-request") {
          state = "✻ THINKING"
        }
      }
      if (state && mode) break
    }
  } catch {
    // Ignore unreadable transcript
  }
  return { state, mode }
}

function getGitInfo(dir) {
  if (!dir) return ""
  try {
    const res = spawnSync("git", ["-C", dir, "--no-optional-locks", "branch", "--show-current"], {
      encoding: "utf8",
      timeout: 800,
    })
    const branch = (res.stdout || "").trim()
    if (!branch) return ""
    const hash = crypto.createHash("sha1").update(dir).digest("hex").slice(0, 12)
    const cachePath = path.join(os.tmpdir(), `agentc-sl-dirty-${hash}`)
    let dirty = ""
    let stale = true
    try {
      const st = fs.statSync(cachePath)
      dirty = fs.readFileSync(cachePath, "utf8").trim()
      stale = Date.now() - st.mtimeMs > 15_000
    } catch {
      stale = true
    }
    if (stale) {
      try {
        fs.writeFileSync(cachePath, dirty)
        const child = spawn(
          "sh",
          [
            "-c",
            `d=$(git -C "$1" --no-optional-locks status --porcelain 2>/dev/null | head -n1); printf '%s' "\${d:+*}" > "$2.tmp" && mv "$2.tmp" "$2"`,
            "_",
            dir,
            cachePath,
          ],
          { detached: true, stdio: "ignore" }
        )
        child.unref()
      } catch {
        // Ignore background refresh error
      }
    }
    return `⎇ ${branch}${dirty}`
  } catch {
    return ""
  }
}

async function main() {
  const cfg = loadConfig()
  const rawInput = await new Promise((resolve) => {
    let data = ""
    process.stdin.setEncoding("utf8")
    process.stdin.on("data", (chunk) => { data += chunk })
    process.stdin.on("end", () => resolve(data))
    process.stdin.on("error", () => resolve(data))
  })

  let payload = {}
  try {
    payload = JSON.parse(rawInput || "{}")
  } catch {
    payload = {}
  }

  const transcript = payload?.transcript_path || ""
  const modelName = payload?.model?.display_name || ""
  const effort = payload?.effort?.level || ""
  const dir = payload?.workspace?.current_dir || payload?.cwd || ""
  const usedPct = payload?.context_window?.used_percentage
  const currentUsage = payload?.context_window?.current_usage
  const currentTokens = currentUsage
    ? (Number(currentUsage.input_tokens) || 0)
      + (Number(currentUsage.cache_creation_input_tokens) || 0)
      + (Number(currentUsage.cache_read_input_tokens) || 0)
    : 0
  const inputTokens = currentTokens > 0 ? currentTokens : payload?.context_window?.total_input_tokens
  const windowSize = payload?.context_window?.context_window_size
  const h5Used = payload?.rate_limits?.five_hour?.used_percentage
  const h5Reset = payload?.rate_limits?.five_hour?.resets_at
  const d7Used = payload?.rate_limits?.seven_day?.used_percentage
  const d7Reset = payload?.rate_limits?.seven_day?.resets_at
  const totalCost = payload?.cost?.total_cost_usd

  const { state, mode } = inferTranscriptInfo(transcript)

  // Line 1
  const l1Model = cfg.showModel && modelName
    ? (effort ? `${modelName} (${capitalize(effort)})` : modelName)
    : ""
  const l1Git = cfg.showGit ? getGitInfo(dir) : ""
  const l1Region = cfg.showRegion && cfg.regionCode ? String(cfg.regionCode).toUpperCase() : ""
  const l1Cost =
    cfg.showCost && typeof totalCost === "number" && Number.isFinite(totalCost) && totalCost > 0
      ? `$${totalCost >= 10 ? totalCost.toFixed(1) : totalCost.toFixed(2)}`
      : ""

  const line1 = joinParts([cfg.showModel ? state : "", l1Model, l1Git, mode, l1Region, l1Cost])

  // Line 2
  let l2Ctx = ""
  if (cfg.showContext && usedPct !== undefined && usedPct !== null && usedPct !== "") {
    const pct = Math.min(100, Math.max(0, Math.round(Number(usedPct))))
    if (Number.isFinite(pct)) {
      const filled = Math.min(8, Math.max(0, Math.round((pct * 8) / 100)))
      const bar = "━".repeat(filled) + "─".repeat(8 - filled)
      l2Ctx = `CTX ${bar} ${pct}%`
      const tokStr = compactNumber(inputTokens)
      const sizeStr = compactNumber(windowSize)
      if (tokStr && sizeStr) {
        l2Ctx += ` (${tokStr}/${sizeStr})`
      }
    }
  }

  let l2H5 = ""
  if (cfg.showRateLimits && h5Used !== undefined && h5Used !== null && h5Used !== "") {
    const left = Math.max(0, Math.round(100 - Number(h5Used)))
    if (Number.isFinite(left)) {
      l2H5 = `5h ${left}% left`
      const reset = untilReset(h5Reset)
      if (reset) l2H5 += ` ↻${reset}`
    }
  }

  let l2D7 = ""
  if (cfg.showRateLimits && d7Used !== undefined && d7Used !== null && d7Used !== "") {
    const left = Math.max(0, Math.round(100 - Number(d7Used)))
    if (Number.isFinite(left)) {
      l2D7 = `7d ${left}% left`
      const reset = untilReset(d7Reset)
      if (reset) l2D7 += ` ↻${reset}`
    }
  }

  const line2 = joinParts([l2Ctx, l2H5, l2D7])

  if (line1) process.stdout.write(line1 + "\n")
  if (line2) process.stdout.write(line2 + "\n")
}

main()
