import AgentIsolation
import Foundation

enum BrowserCapabilityPack {
  static func tools() -> [HostMCPToolDefinition] {
    [
      browserOpenURLTool(),
      browserListTabsTool(),
      browserNavigateTool(),
      browserCapturePageTool(),
      browserHTTPProbeTool(),
    ]
  }

  /// Pure boundary validator permitting ONLY `http://` and `https://` URLs with a non-empty host.
  static func validateHTTPURL(_ raw: String) throws -> URL {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw HostMCPToolError.invalidArgument("URL must not be empty.")
    }
    guard !trimmed.hasPrefix("-") else {
      throw HostMCPToolError.invalidArgument("URL must not start with '-'.")
    }
    guard
      !trimmed.unicodeScalars.contains(where: { $0.value == 0 || $0.value < 0x20 || $0.value == 0x7F })
    else {
      throw HostMCPToolError.invalidArgument("URL contains control characters.")
    }
    guard let components = URLComponents(string: trimmed),
      let scheme = components.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = components.host,
      !host.isEmpty,
      let url = components.url
    else {
      throw HostMCPToolError.invalidArgument(
        "Only valid http:// and https:// URLs with a non-empty host are permitted."
      )
    }
    return url
  }

  private static func resolveChromiumExecutable(_ ctx: HostMCPToolContext) -> String? {
    let macCandidates = [
      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
      "/Applications/Chromium.app/Contents/MacOS/Chromium",
      "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
      "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
    ]
    for path in macCandidates where HostCommandResolver.isExecutableRegularFile(path) {
      return path
    }
    for name in ["google-chrome", "chromium", "chromium-browser"] {
      if let found = ctx.resolveExecutable(name) {
        return found
      }
    }
    return nil
  }

  // MARK: - browser_open_url

  private static func browserOpenURLTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .browser,
      name: "browser_open_url",
      description: "Open a validated http/https URL in the default macOS host browser.",
      inputSchema: [
        "type": "object",
        "properties": [
          "url": ["type": "string", "description": "http:// or https:// URL to open."]
        ],
        "required": ["url"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
      handler: { ctx, args in
        guard let rawURL = args["url"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'url' is required.")
        }
        let url = try validateHTTPURL(rawURL)
        let out = try ctx.runHostProcess(
          executable: "/usr/bin/open",
          arguments: [url.absoluteString],
          timeoutSeconds: 15)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "open", seconds: 15)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "open", exitCode: out.exitCode, stderr: out.combinedText)
        }
        return .text("Opened \(url.absoluteString) on macOS.", summary: "Opened \(url.host ?? "URL")")
      }
    )
  }

  // MARK: - browser_list_tabs

  private static func browserListTabsTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .browser,
      name: "browser_list_tabs",
      description:
        "List open tab titles and URLs from running Chrome and/or Safari windows on macOS (read-only, no JS execution).",
      inputSchema: [
        "type": "object",
        "properties": [
          "browser": [
            "type": "string",
            "enum": ["chrome", "safari", "auto"],
            "description": "Browser to inspect: 'chrome', 'safari', or 'auto' (default).",
          ]
        ],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, args in
        let browser = (args["browser"]?.stringValue ?? "auto").lowercased()
        guard ["chrome", "safari", "auto"].contains(browser) else {
          throw HostMCPToolError.invalidArgument(
            "Invalid 'browser'. Expected 'chrome', 'safari', or 'auto'.")
        }

        let targets: [(key: String, appName: String, script: String)] = [
          (
            "chrome",
            "Google Chrome",
            """
            if application "Google Chrome" is running then
              tell application "Google Chrome"
                set outLines to {}
                repeat with w in windows
                  repeat with t in tabs of w
                    set end of outLines to (URL of t) & tab & (title of t)
                  end repeat
                end repeat
                set AppleScript's text item delimiters to linefeed
                return outLines as text
              end tell
            end if
            return ""
            """
          ),
          (
            "safari",
            "Safari",
            """
            if application "Safari" is running then
              tell application "Safari"
                set outLines to {}
                repeat with w in windows
                  repeat with t in tabs of w
                    set end of outLines to (URL of t) & tab & (name of t)
                  end repeat
                end repeat
                set AppleScript's text item delimiters to linefeed
                return outLines as text
              end tell
            end if
            return ""
            """
          ),
        ]

        var allTabs: [JSONValue] = []
        for target in targets where browser == "auto" || browser == target.key {
          let out = try ctx.runHostProcess(
            executable: "/usr/bin/osascript",
            arguments: ["-e", target.script],
            timeoutSeconds: 15)
          guard out.exitCode == 0 else { continue }
          for rawLine in out.stdoutText.split(separator: "\n") {
            let line = String(rawLine)
            guard !line.isEmpty else { continue }
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            let tabURL = parts.first ?? ""
            let tabTitle = parts.count > 1 ? parts[1] : ""
            allTabs.append([
              "browser": .string(target.appName),
              "url": .string(tabURL),
              "title": .string(tabTitle),
            ])
          }
        }

        let payload: JSONValue = [
          "count": .int(allTabs.count),
          "tabs": .array(allTabs),
        ]
        return .text(payload.prettyJSONString, summary: "Listed \(allTabs.count) browser tab(s)")
      }
    )
  }

  // MARK: - browser_navigate

  private static func browserNavigateTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .browser,
      name: "browser_navigate",
      description: "Navigate or open a validated http/https URL in Chrome or Safari on macOS.",
      inputSchema: [
        "type": "object",
        "properties": [
          "url": ["type": "string", "description": "http:// or https:// URL to navigate to."],
          "browser": [
            "type": "string",
            "enum": ["chrome", "safari", "auto"],
            "description": "Target browser: 'chrome', 'safari', or 'auto' (default).",
          ],
        ],
        "required": ["url"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
      handler: { ctx, args in
        guard let rawURL = args["url"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'url' is required.")
        }
        let url = try validateHTTPURL(rawURL)
        let browser = (args["browser"]?.stringValue ?? "auto").lowercased()
        guard ["chrome", "safari", "auto"].contains(browser) else {
          throw HostMCPToolError.invalidArgument(
            "Invalid 'browser'. Expected 'chrome', 'safari', or 'auto'.")
        }

        // URL is passed via AppleScript argv (`on run argv`), never interpolated into script text.
        let script: String
        switch browser {
        case "chrome":
          script = """
            on run argv
              set targetURL to item 1 of argv
              tell application "Google Chrome"
                activate
                if (count of windows) = 0 then
                  make new window
                end if
                set URL of active tab of front window to targetURL
              end tell
            end run
            """
        case "safari":
          script = """
            on run argv
              set targetURL to item 1 of argv
              tell application "Safari"
                activate
                if (count of windows) = 0 then
                  make new document with properties {URL:targetURL}
                else
                  set URL of current tab of front window to targetURL
                end if
              end tell
            end run
            """
        default:
          script = """
            on run argv
              set targetURL to item 1 of argv
              if application "Google Chrome" is running then
                tell application "Google Chrome"
                  activate
                  if (count of windows) = 0 then make new window
                  set URL of active tab of front window to targetURL
                end tell
              else
                tell application "Safari"
                  activate
                  if (count of windows) = 0 then
                    make new document with properties {URL:targetURL}
                  else
                    set URL of current tab of front window to targetURL
                  end if
                end tell
              end if
            end run
            """
        }

        let out = try ctx.runHostProcess(
          executable: "/usr/bin/osascript",
          arguments: ["-e", script, "--", url.absoluteString],
          timeoutSeconds: 20)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "osascript browser_navigate", seconds: 20)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "osascript browser_navigate", exitCode: out.exitCode, stderr: out.combinedText)
        }
        return .text(
          "Navigated \(browser) to \(url.absoluteString).",
          summary: "Navigated to \(url.host ?? "URL")")
      }
    )
  }

  // MARK: - browser_capture_page

  private static func browserCapturePageTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .browser,
      name: "browser_capture_page",
      description:
        "Capture a headless screenshot or DOM snapshot of a validated http/https URL using an isolated temporary browser profile (never reads host browser cookies).",
      inputSchema: [
        "type": "object",
        "properties": [
          "url": ["type": "string", "description": "http:// or https:// URL to capture."],
          "mode": [
            "type": "string",
            "enum": ["screenshot", "dom"],
            "description": "Capture mode: 'screenshot' (default) or 'dom'.",
          ],
          "width": [
            "type": "integer",
            "description": "Viewport width in pixels (320..2560, default: 1280).",
          ],
          "height": [
            "type": "integer",
            "description": "Viewport height in pixels (320..2560, default: 800).",
          ],
        ],
        "required": ["url"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true),
      handler: { ctx, args in
        guard let rawURL = args["url"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'url' is required.")
        }
        let url = try validateHTTPURL(rawURL)
        let mode = (args["mode"]?.stringValue ?? "screenshot").lowercased()
        guard mode == "screenshot" || mode == "dom" else {
          throw HostMCPToolError.invalidArgument("Invalid 'mode'. Expected 'screenshot' or 'dom'.")
        }
        let width = min(max(args["width"]?.intValue ?? 1280, 320), 2560)
        let height = min(max(args["height"]?.intValue ?? 800, 320), 2560)

        guard let chromeBin = resolveChromiumExecutable(ctx) else {
          throw HostMCPToolError.toolUnavailable(
            "No Chromium-based browser (Google Chrome, Chromium, Microsoft Edge, or Brave) was found on the macOS host. Install Chrome or use browser_http_probe for raw HTTP inspection."
          )
        }

        let tempProfileDir = FileManager.default.temporaryDirectory
          .appendingPathComponent("agentc-headless-profile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
          at: tempProfileDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempProfileDir) }

        var chromeArgs = [
          "--headless=new",
          "--disable-gpu",
          "--no-first-run",
          "--no-default-browser-check",
          "--disable-extensions",
          "--user-data-dir=\(tempProfileDir.path)",
          "--window-size=\(width),\(height)",
        ]

        if mode == "screenshot" {
          let tmpPNG = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentc-page-shot-\(UUID().uuidString).png")
          defer { try? FileManager.default.removeItem(at: tmpPNG) }
          chromeArgs.append("--screenshot=\(tmpPNG.path)")
          chromeArgs.append(url.absoluteString)

          let out = try ctx.runHostProcess(
            executable: chromeBin, arguments: chromeArgs, timeoutSeconds: 45)
          if out.timedOut {
            throw HostMCPToolError.timedOut(command: "chrome --screenshot", seconds: 45)
          }
          guard out.exitCode == 0,
            let pngData = try? Data(contentsOf: tmpPNG),
            !pngData.isEmpty
          else {
            throw HostMCPToolError.processFailed(
              command: "chrome --screenshot", exitCode: out.exitCode, stderr: out.combinedText)
          }
          return HostMCPToolResult(
            content: [
              .image(
                base64: pngData.base64EncodedString(),
                mimeType: "image/png",
                rawPNGData: pngData
              ),
              .text("Captured \(width)x\(height) screenshot of \(url.absoluteString) (\(pngData.count) bytes)."),
            ],
            isError: false,
            summary: "Captured screenshot of \(url.host ?? "page")"
          )
        } else {
          chromeArgs.append("--dump-dom")
          chromeArgs.append(url.absoluteString)
          let out = try ctx.runHostProcess(
            executable: chromeBin, arguments: chromeArgs, timeoutSeconds: 45,
            maxOutputBytes: 128 * 1024)
          if out.timedOut {
            throw HostMCPToolError.timedOut(command: "chrome --dump-dom", seconds: 45)
          }
          guard out.exitCode == 0 else {
            throw HostMCPToolError.processFailed(
              command: "chrome --dump-dom", exitCode: out.exitCode, stderr: out.combinedText)
          }
          return .text(out.stdoutText, summary: "Captured DOM of \(url.host ?? "page")")
        }
      }
    )
  }

  // MARK: - browser_http_probe

  private static func browserHTTPProbeTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .browser,
      name: "browser_http_probe",
      description:
        "Probe an http/https URL from the macOS host (useful for verifying localhost dev servers) and return status, headers, and a bounded body preview.",
      inputSchema: [
        "type": "object",
        "properties": [
          "url": ["type": "string", "description": "http:// or https:// URL to probe."],
          "method": [
            "type": "string",
            "enum": ["GET", "HEAD"],
            "description": "HTTP method: 'GET' (default) or 'HEAD'.",
          ],
        ],
        "required": ["url"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true),
      handler: { _, args in
        guard let rawURL = args["url"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'url' is required.")
        }
        let url = try validateHTTPURL(rawURL)
        let method = (args["method"]?.stringValue ?? "GET").uppercased()
        guard method == "GET" || method == "HEAD" else {
          throw HostMCPToolError.invalidArgument("Invalid 'method'. Expected 'GET' or 'HEAD'.")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
          throw HostMCPToolError.executionFailed("Received non-HTTP response.")
        }

        var headersObj: [String: JSONValue] = [:]
        for (key, value) in http.allHeaderFields {
          let k = String(describing: key)
          if k.lowercased() == "set-cookie" { continue }
          headersObj[k] = .string(String(describing: value))
        }

        let previewLimit = 8 * 1024
        let bodyPreview: String
        if method == "HEAD" || data.isEmpty {
          bodyPreview = ""
        } else {
          let slice = data.prefix(previewLimit)
          bodyPreview = String(decoding: slice, as: UTF8.self)
        }

        let payload: JSONValue = [
          "url": .string(http.url?.absoluteString ?? url.absoluteString),
          "method": .string(method),
          "status": .int(http.statusCode),
          "bytes": .int(data.count),
          "truncated": .bool(data.count > previewLimit),
          "headers": .object(headersObj),
          "body_preview": .string(bodyPreview),
        ]
        return .text(
          payload.prettyJSONString,
          summary: "\(method) \(url.host ?? "host") → HTTP \(http.statusCode)")
      }
    )
  }
}
