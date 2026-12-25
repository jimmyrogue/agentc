import AgentIsolation
import Foundation

enum DeviceCapabilityPack {
  enum Platform: String, Sendable {
    case ios
    case android
    case harmony

    static func parse(_ raw: String?) throws -> Platform {
      guard let raw, let platform = Platform(rawValue: raw.lowercased()) else {
        throw HostMCPToolError.invalidArgument(
          "Invalid 'platform'. Expected 'ios', 'android', or 'harmony'.")
      }
      return platform
    }
  }

  static func tools() -> [HostMCPToolDefinition] {
    [
      deviceListTool(),
      deviceLogsTool(),
      deviceScreenshotTool(),
      deviceInstallTool(),
      deviceLaunchTool(),
      deviceCopyFromTool(),
      deviceUninstallTool(),
    ]
  }

  // MARK: - device_list

  private static func deviceListTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .device,
      name: "device_list",
      description:
        "List connected physical iOS (xcrun devicectl), Android (adb), and HarmonyOS (hdc) devices.",
      inputSchema: [
        "type": "object",
        "properties": [:],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, _ in
        var toolchains: [String: JSONValue] = [:]
        var devices: [JSONValue] = []

        // 1. iOS via xcrun devicectl
        if let xcrun = ctx.resolveExecutable("xcrun") {
          toolchains["ios_devicectl"] = .string("available")
          let tmpJSON = FileManager.default.temporaryDirectory
            .appendingPathComponent("devicectl-\(UUID().uuidString).json")
          defer { try? FileManager.default.removeItem(at: tmpJSON) }
          let out = try? ctx.runHostProcess(
            executable: xcrun,
            arguments: ["devicectl", "list", "devices", "--json-output", tmpJSON.path],
            timeoutSeconds: 15)
          if out?.exitCode == 0,
            let data = try? Data(contentsOf: tmpJSON),
            let parsed = try? JSONDecoder().decode(JSONValue.self, from: data),
            let list = parsed.objectValue?["result"]?.objectValue?["devices"]?.arrayValue
          {
            for item in list {
              guard let obj = item.objectValue else { continue }
              let id =
                obj["hardwareProperties"]?.objectValue?["udid"]?.stringValue
                ?? obj["identifier"]?.stringValue ?? ""
              let name = obj["deviceProperties"]?.objectValue?["name"]?.stringValue ?? "iOS Device"
              let state =
                obj["connectionProperties"]?.objectValue?["tunnelState"]?.stringValue
                ?? obj["connectionProperties"]?.objectValue?["pairingState"]?.stringValue ?? "known"
              if !id.isEmpty {
                devices.append([
                  "platform": "ios",
                  "id": .string(id),
                  "name": .string(name),
                  "state": .string(state),
                ])
              }
            }
          }
        } else {
          toolchains["ios_devicectl"] = .string("missing")
        }

        // 2. Android via adb
        if let adb = ctx.resolveExecutable("adb") {
          toolchains["android_adb"] = .string("available")
          if let out = try? ctx.runHostProcess(
            executable: adb, arguments: ["devices", "-l"], timeoutSeconds: 10),
            out.exitCode == 0
          {
            for rawLine in out.stdoutText.split(separator: "\n") {
              let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
              if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") {
                continue
              }
              let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
              guard tokens.count >= 2 else { continue }
              let id = tokens[0]
              let state = tokens[1]
              let model = tokens.first(where: { $0.hasPrefix("model:") })?
                .replacingOccurrences(of: "model:", with: "") ?? id
              devices.append([
                "platform": "android",
                "id": .string(id),
                "name": .string(model),
                "state": .string(state),
              ])
            }
          }
        } else {
          toolchains["android_adb"] = .string("missing")
        }

        // 3. HarmonyOS via hdc
        if let hdc = ctx.resolveExecutable("hdc") {
          toolchains["harmony_hdc"] = .string("available")
          if let out = try? ctx.runHostProcess(
            executable: hdc, arguments: ["list", "targets", "-v"], timeoutSeconds: 10),
            out.exitCode == 0
          {
            for rawLine in out.stdoutText.split(separator: "\n") {
              let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
              if line.isEmpty || line == "[Empty]" { continue }
              let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
              guard let id = tokens.first else { continue }
              let state = tokens.count > 2 ? tokens[2] : "connected"
              devices.append([
                "platform": "harmony",
                "id": .string(id),
                "name": .string(id),
                "state": .string(state),
              ])
            }
          }
        } else {
          toolchains["harmony_hdc"] = .string("missing")
        }

        let payload: JSONValue = [
          "toolchains": .object(toolchains),
          "count": .int(devices.count),
          "devices": .array(devices),
        ]
        return .text(payload.prettyJSONString, summary: "Detected \(devices.count) device(s)")
      }
    )
  }

  // MARK: - device_logs

  private static func deviceLogsTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .device,
      name: "device_logs",
      description:
        "Fetch a bounded non-blocking snapshot of recent logs from an Android, HarmonyOS, or iOS device.",
      inputSchema: [
        "type": "object",
        "properties": [
          "platform": [
            "type": "string",
            "enum": ["android", "ios", "harmony"],
            "description": "Target device platform.",
          ],
          "device_id": ["type": "string", "description": "Device serial/UDID."],
          "filter": [
            "type": "string",
            "description": "Optional substring filter (tag or package name).",
          ],
          "lines": [
            "type": "integer",
            "description": "Number of log lines to return (10..500, default: 100).",
          ],
        ],
        "required": ["platform", "device_id"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, args in
        let platform = try Platform.parse(args["platform"]?.stringValue)
        guard let rawId = args["device_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'device_id' is required.")
        }
        let deviceId = try ctx.validateIdentifierToken(rawId, allowSlash: false, allowDot: true)
        let lineCount = min(max(args["lines"]?.intValue ?? 100, 10), 500)
        let filter: String?
        if let rawFilter = args["filter"]?.stringValue, !rawFilter.isEmpty {
          filter = try ctx.validateSafeOptionValue(rawFilter, field: "filter")
        } else {
          filter = nil
        }

        let rawLogs: String
        switch platform {
        case .android:
          guard let adb = ctx.resolveExecutable("adb") else {
            throw HostMCPToolError.toolUnavailable("'adb' is not installed.")
          }
          let fetchCount = filter != nil ? min(lineCount * 5, 2000) : lineCount
          let out = try ctx.runHostProcess(
            executable: adb,
            arguments: ["-s", deviceId, "logcat", "-d", "-t", "\(fetchCount)"],
            timeoutSeconds: 20)
          if out.timedOut {
            throw HostMCPToolError.timedOut(command: "adb logcat", seconds: 20)
          }
          guard out.exitCode == 0 else {
            throw HostMCPToolError.processFailed(
              command: "adb logcat", exitCode: out.exitCode, stderr: out.combinedText)
          }
          rawLogs = out.stdoutText

        case .harmony:
          guard let hdc = ctx.resolveExecutable("hdc") else {
            throw HostMCPToolError.toolUnavailable("'hdc' is not installed.")
          }
          let out = try ctx.runHostProcess(
            executable: hdc,
            arguments: ["-t", deviceId, "shell", "hilog", "-x"],
            timeoutSeconds: 20)
          if out.timedOut {
            throw HostMCPToolError.timedOut(command: "hdc hilog", seconds: 20)
          }
          guard out.exitCode == 0 else {
            throw HostMCPToolError.processFailed(
              command: "hdc hilog", exitCode: out.exitCode, stderr: out.combinedText)
          }
          rawLogs = out.stdoutText

        case .ios:
          if let idevicesyslog = ctx.resolveExecutable("idevicesyslog") {
            let out = try ctx.runHostProcess(
              executable: idevicesyslog,
              arguments: ["-u", deviceId],
              timeoutSeconds: 2.5,
              maxOutputBytes: 256 * 1024)
            rawLogs = out.stdoutText
          } else {
            throw HostMCPToolError.toolUnavailable(
              "Non-blocking physical iOS log capture requires 'idevicesyslog' (libimobiledevice). For iOS Simulators, use Xcode/simctl."
            )
          }
        }

        var lines = rawLogs.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let filter {
          let needle = filter.lowercased()
          lines = lines.filter { $0.lowercased().contains(needle) }
        }
        let resultText = lines.suffix(lineCount).joined(separator: "\n")
        return .text(
          resultText,
          summary: "Fetched \(min(lines.count, lineCount)) \(platform.rawValue) log lines")
      }
    )
  }

  // MARK: - device_screenshot

  private static func deviceScreenshotTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .device,
      name: "device_screenshot",
      description: "Capture a PNG screenshot from a connected Android, HarmonyOS, or iOS device.",
      inputSchema: [
        "type": "object",
        "properties": [
          "platform": [
            "type": "string",
            "enum": ["android", "ios", "harmony"],
            "description": "Target device platform.",
          ],
          "device_id": ["type": "string", "description": "Device serial/UDID."],
        ],
        "required": ["platform", "device_id"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, args in
        let platform = try Platform.parse(args["platform"]?.stringValue)
        guard let rawId = args["device_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'device_id' is required.")
        }
        let deviceId = try ctx.validateIdentifierToken(rawId, allowSlash: false, allowDot: true)

        let pngData: Data
        switch platform {
        case .android:
          guard let adb = ctx.resolveExecutable("adb") else {
            throw HostMCPToolError.toolUnavailable("'adb' is not installed.")
          }
          let out = try ctx.runHostProcess(
            executable: adb,
            arguments: ["-s", deviceId, "exec-out", "screencap", "-p"],
            timeoutSeconds: 20,
            maxOutputBytes: 16 * 1024 * 1024)
          if out.timedOut {
            throw HostMCPToolError.timedOut(command: "adb screencap", seconds: 20)
          }
          guard out.exitCode == 0, !out.stdout.isEmpty else {
            throw HostMCPToolError.processFailed(
              command: "adb screencap", exitCode: out.exitCode, stderr: out.stderrText)
          }
          pngData = out.stdout

        case .harmony:
          guard let hdc = ctx.resolveExecutable("hdc") else {
            throw HostMCPToolError.toolUnavailable("'hdc' is not installed.")
          }
          let remotePath = "/data/local/tmp/shot-\(UUID().uuidString.prefix(8)).jpeg"
          let localFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("hdc-shot-\(UUID().uuidString).png")
          defer {
            try? FileManager.default.removeItem(at: localFile)
            _ = try? ctx.runHostProcess(
              executable: hdc, arguments: ["-t", deviceId, "shell", "rm", "-f", remotePath],
              timeoutSeconds: 10, stopsWhenCancelled: false)
          }
          let cap = try ctx.runHostProcess(
            executable: hdc,
            arguments: ["-t", deviceId, "shell", "snapshot_display", "-f", remotePath],
            timeoutSeconds: 20)
          guard cap.exitCode == 0 else {
            throw HostMCPToolError.processFailed(
              command: "hdc snapshot_display", exitCode: cap.exitCode, stderr: cap.combinedText)
          }
          let recv = try ctx.runHostProcess(
            executable: hdc,
            arguments: ["-t", deviceId, "file", "recv", remotePath, localFile.path],
            timeoutSeconds: 20)
          guard recv.exitCode == 0, let data = try? Data(contentsOf: localFile), !data.isEmpty
          else {
            throw HostMCPToolError.processFailed(
              command: "hdc file recv", exitCode: recv.exitCode, stderr: recv.combinedText)
          }
          pngData = data

        case .ios:
          let localFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("ios-shot-\(UUID().uuidString).png")
          defer { try? FileManager.default.removeItem(at: localFile) }

          var devicectlError: String? = nil
          if let xcrun = ctx.resolveExecutable("xcrun") {
            let out = try ctx.runHostProcess(
              executable: xcrun,
              arguments: [
                "devicectl", "device", "capture", "screenshot",
                "--device", deviceId,
                "--destination", localFile.path,
                "--timeout", "20",
              ],
              timeoutSeconds: 25)
            if !out.timedOut, out.exitCode == 0,
              let data = try? Data(contentsOf: localFile), !data.isEmpty
            {
              pngData = data
              break
            }
            let detail = out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if out.timedOut {
              devicectlError = "xcrun devicectl screenshot timed out (ensure the iOS device is unlocked and awake)."
            } else if !detail.isEmpty {
              devicectlError = detail
            } else {
              devicectlError = "xcrun devicectl screenshot exited with code \(out.exitCode)."
            }
            try? FileManager.default.removeItem(at: localFile)
          }

          guard let shotBin = ctx.resolveExecutable("idevicescreenshot") else {
            if let devicectlError {
              throw HostMCPToolError.executionFailed(
                "Physical iOS screenshot failed: \(devicectlError) Ensure the device is unlocked and trusted."
              )
            }
            throw HostMCPToolError.toolUnavailable(
              "Physical iOS screenshot requires Xcode 'xcrun devicectl device capture screenshot' or 'idevicescreenshot' (libimobiledevice). For simulators, use simctl_screenshot."
            )
          }
          let out = try ctx.runHostProcess(
            executable: shotBin,
            arguments: ["-u", deviceId, localFile.path],
            timeoutSeconds: 20)
          guard out.exitCode == 0, let data = try? Data(contentsOf: localFile), !data.isEmpty
          else {
            // On iOS 17+ CoreDevice devices, legacy idevicescreenshot always fails with
            // "Could not start screenshotr service: Invalid service". Surface the real
            // devicectl error instead of hiding it behind the obsolete screenshotr message.
            if let devicectlError {
              throw HostMCPToolError.executionFailed(
                "Physical iOS screenshot failed: \(devicectlError) Ensure the device is unlocked and awake."
              )
            }
            throw HostMCPToolError.processFailed(
              command: "idevicescreenshot", exitCode: out.exitCode, stderr: out.combinedText)
          }
          pngData = data
        }

        let mimeType: String =
          pngData.starts(with: [0x89, 0x50, 0x4E, 0x47] as [UInt8]) ? "image/png" : "image/jpeg"
        return HostMCPToolResult(
          content: [
            .image(
              base64: pngData.base64EncodedString(),
              mimeType: mimeType,
              rawPNGData: pngData
            ),
            .text("Captured \(platform.rawValue) screenshot from \(deviceId) (\(pngData.count) bytes)."),
          ],
          isError: false,
          summary: "\(platform.rawValue) screenshot (\(pngData.count) bytes)"
        )
      }
    )
  }

  // MARK: - device_install

  private static func deviceInstallTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .device,
      name: "device_install",
      description:
        "Install a workspace-local app artifact (.apk, .hap, .app, or .ipa) onto a connected device.",
      inputSchema: [
        "type": "object",
        "properties": [
          "platform": [
            "type": "string",
            "enum": ["android", "ios", "harmony"],
            "description": "Target device platform.",
          ],
          "device_id": ["type": "string", "description": "Device serial/UDID."],
          "artifact_path": [
            "type": "string",
            "description": "Workspace-relative path to .apk, .hap, .app, or .ipa.",
          ],
        ],
        "required": ["platform", "device_id", "artifact_path"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        let platform = try Platform.parse(args["platform"]?.stringValue)
        guard let rawId = args["device_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'device_id' is required.")
        }
        let deviceId = try ctx.validateIdentifierToken(rawId, allowSlash: false, allowDot: true)
        guard let rawArtifact = args["artifact_path"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'artifact_path' is required.")
        }
        let resolvedArtifact = try ctx.resolveWorkspaceRelativePath(rawArtifact, mustExist: true)
        let ext = URL(fileURLWithPath: resolvedArtifact).pathExtension.lowercased()

        let allowedExtensions: Set<String>
        switch platform {
        case .android: allowedExtensions = ["apk"]
        case .harmony: allowedExtensions = ["hap"]
        case .ios: allowedExtensions = ["app", "ipa"]
        }
        guard allowedExtensions.contains(ext) else {
          throw HostMCPToolError.invalidArgument(
            "Invalid artifact extension '.\(ext)' for \(platform.rawValue). Allowed: \(allowedExtensions.sorted().map { ".\($0)" }.joined(separator: ", "))."
          )
        }

        let out: HostProcessOutput
        let cmdLabel: String
        switch platform {
        case .android:
          guard let adb = ctx.resolveExecutable("adb") else {
            throw HostMCPToolError.toolUnavailable("'adb' is not installed.")
          }
          cmdLabel = "adb install"
          out = try ctx.runHostProcess(
            executable: adb,
            arguments: ["-s", deviceId, "install", "-r", resolvedArtifact],
            timeoutSeconds: 120)
        case .harmony:
          guard let hdc = ctx.resolveExecutable("hdc") else {
            throw HostMCPToolError.toolUnavailable("'hdc' is not installed.")
          }
          cmdLabel = "hdc install"
          out = try ctx.runHostProcess(
            executable: hdc,
            arguments: ["-t", deviceId, "install", "-r", resolvedArtifact],
            timeoutSeconds: 120)
        case .ios:
          guard let xcrun = ctx.resolveExecutable("xcrun") else {
            throw HostMCPToolError.toolUnavailable("'xcrun' is not installed.")
          }
          cmdLabel = "xcrun devicectl install"
          out = try ctx.runHostProcess(
            executable: xcrun,
            arguments: ["devicectl", "device", "install", "app", "--device", deviceId, resolvedArtifact],
            timeoutSeconds: 180)
        }

        if out.timedOut {
          throw HostMCPToolError.timedOut(command: cmdLabel, seconds: 120)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: cmdLabel, exitCode: out.exitCode, stderr: out.combinedText)
        }
        return .text(
          out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines),
          summary: "Installed artifact onto \(platform.rawValue) device \(deviceId)")
      }
    )
  }

  // MARK: - device_launch

  private static func deviceLaunchTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .device,
      name: "device_launch",
      description: "Launch an installed application on an Android, HarmonyOS, or iOS device, with optional restart and launch arguments.",
      inputSchema: [
        "type": "object",
        "properties": [
          "platform": [
            "type": "string",
            "enum": ["android", "ios", "harmony"],
            "description": "Target device platform.",
          ],
          "device_id": ["type": "string", "description": "Device serial/UDID."],
          "app_id": [
            "type": "string",
            "description": "Bundle ID, package name, or package/activity component.",
          ],
          "terminate_existing": [
            "type": "boolean",
            "description": "Terminate any existing running instance of the app before launching (default: false).",
          ],
          "launch_arguments": [
            "type": "array",
            "items": ["type": "string"],
            "description": "Optional arguments passed to the launched iOS application process (e.g. ['-UITesting']).",
          ],
        ],
        "required": ["platform", "device_id", "app_id"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        let platform = try Platform.parse(args["platform"]?.stringValue)
        guard let rawId = args["device_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'device_id' is required.")
        }
        let deviceId = try ctx.validateIdentifierToken(rawId, allowSlash: false, allowDot: true)
        guard let rawAppId = args["app_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'app_id' is required.")
        }
        let appId = try ctx.validateIdentifierToken(
          rawAppId, allowSlash: platform != .ios, allowDot: true)
        let terminateExisting = args["terminate_existing"]?.boolValue ?? false
        let launchArguments: [String]
        if let rawLaunchArgs = args["launch_arguments"] {
          guard let parsed = rawLaunchArgs.stringArrayValue else {
            throw HostMCPToolError.invalidArgument("'launch_arguments' must be an array of strings.")
          }
          for arg in parsed {
            guard !arg.contains("\0") else {
              throw HostMCPToolError.invalidArgument("Launch arguments must not contain NUL bytes.")
            }
          }
          launchArguments = parsed
        } else {
          launchArguments = []
        }

        let out: HostProcessOutput
        let cmdLabel: String
        switch platform {
        case .android:
          guard let adb = ctx.resolveExecutable("adb") else {
            throw HostMCPToolError.toolUnavailable("'adb' is not installed.")
          }
          cmdLabel = "adb launch"
          let packageName = String(appId.split(separator: "/", maxSplits: 1).first ?? Substring(appId))
          if terminateExisting {
            _ = try? ctx.runHostProcess(
              executable: adb,
              arguments: ["-s", deviceId, "shell", "am", "force-stop", packageName],
              timeoutSeconds: 15)
          }
          let adbArgs: [String]
          if appId.contains("/") {
            adbArgs = ["-s", deviceId, "shell", "am", "start", "-n", appId]
          } else {
            adbArgs = [
              "-s", deviceId, "shell", "monkey", "-p", appId,
              "-c", "android.intent.category.LAUNCHER", "1",
            ]
          }
          out = try ctx.runHostProcess(executable: adb, arguments: adbArgs, timeoutSeconds: 30)

        case .harmony:
          guard let hdc = ctx.resolveExecutable("hdc") else {
            throw HostMCPToolError.toolUnavailable("'hdc' is not installed.")
          }
          cmdLabel = "hdc aa start"
          let parts = appId.split(separator: "/", maxSplits: 1).map(String.init)
          let bundle = parts[0]
          let ability = parts.count > 1 ? parts[1] : "EntryAbility"
          if terminateExisting {
            _ = try? ctx.runHostProcess(
              executable: hdc,
              arguments: ["-t", deviceId, "shell", "aa", "force-stop", bundle],
              timeoutSeconds: 15)
          }
          out = try ctx.runHostProcess(
            executable: hdc,
            arguments: ["-t", deviceId, "shell", "aa", "start", "-a", ability, "-b", bundle],
            timeoutSeconds: 30)

        case .ios:
          guard let xcrun = ctx.resolveExecutable("xcrun") else {
            throw HostMCPToolError.toolUnavailable("'xcrun' is not installed.")
          }
          cmdLabel = "xcrun devicectl launch"
          var devicectlArgs = ["devicectl", "device", "process", "launch"]
          if terminateExisting {
            devicectlArgs.append("--terminate-existing")
          }
          devicectlArgs.append(contentsOf: ["--device", deviceId, "--", appId])
          devicectlArgs.append(contentsOf: launchArguments)
          out = try ctx.runHostProcess(
            executable: xcrun,
            arguments: devicectlArgs,
            timeoutSeconds: 45)
        }

        if out.timedOut {
          throw HostMCPToolError.timedOut(command: cmdLabel, seconds: 45)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: cmdLabel, exitCode: out.exitCode, stderr: out.combinedText)
        }
        return .text(
          out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines),
          summary: "Launched \(appId) on \(deviceId)")
      }
    )
  }

  // MARK: - device_copy_from

  private static func deviceCopyFromTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .device,
      name: "device_copy_from",
      description:
        "Copy a file or directory from a connected iOS app data directory, Android device, or HarmonyOS device into a workspace-relative destination path.",
      inputSchema: [
        "type": "object",
        "properties": [
          "platform": [
            "type": "string",
            "enum": ["ios", "android", "harmony"],
            "description": "Target device platform.",
          ],
          "device_id": ["type": "string", "description": "Device serial/UDID."],
          "app_id": [
            "type": "string",
            "description": "Required for iOS: application bundle identifier whose data directory is read.",
          ],
          "source_path": [
            "type": "string",
            "description": "Remote source path (for iOS, relative inside app data such as 'Documents/result.txt'; for Android/HarmonyOS, device file path).",
          ],
          "destination_path": [
            "type": "string",
            "description": "Workspace-relative destination path where the copied file or directory will be saved.",
          ],
        ],
        "required": ["platform", "device_id", "source_path", "destination_path"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        let platform = try Platform.parse(args["platform"]?.stringValue)
        guard let rawId = args["device_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'device_id' is required.")
        }
        let deviceId = try ctx.validateIdentifierToken(rawId, allowSlash: false, allowDot: true)
        guard let rawSource = args["source_path"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'source_path' is required.")
        }
        let sourcePath = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourcePath.isEmpty, !sourcePath.hasPrefix("-"), !sourcePath.contains("\0") else {
          throw HostMCPToolError.invalidArgument("Invalid 'source_path'.")
        }
        if sourcePath.split(separator: "/").contains("..") {
          throw HostMCPToolError.invalidArgument("'source_path' must not contain '..'.")
        }
        guard let rawDest = args["destination_path"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'destination_path' is required.")
        }
        let resolvedDest = try ctx.resolveWorkspaceRelativePath(rawDest, mustExist: false)
        let parentDir = URL(fileURLWithPath: resolvedDest).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let out: HostProcessOutput
        let cmdLabel: String
        switch platform {
        case .ios:
          guard let rawAppId = args["app_id"]?.stringValue, !rawAppId.isEmpty else {
            throw HostMCPToolError.invalidArgument("'app_id' is required when platform is 'ios'.")
          }
          guard !sourcePath.hasPrefix("/") else {
            throw HostMCPToolError.invalidArgument(
              "For iOS, 'source_path' must be relative to the app data directory (e.g. 'Documents/report.txt')."
            )
          }
          let appId = try ctx.validateIdentifierToken(rawAppId, allowSlash: false, allowDot: true)
          guard let xcrun = ctx.resolveExecutable("xcrun") else {
            throw HostMCPToolError.toolUnavailable("'xcrun' is not installed.")
          }
          cmdLabel = "xcrun devicectl copy from"
          out = try ctx.runHostProcess(
            executable: xcrun,
            arguments: [
              "devicectl", "device", "copy", "from",
              "--device", deviceId,
              "--domain-type", "appDataContainer",
              "--domain-identifier", appId,
              "--source", sourcePath,
              "--destination", resolvedDest,
            ],
            timeoutSeconds: 90)

        case .android:
          guard let adb = ctx.resolveExecutable("adb") else {
            throw HostMCPToolError.toolUnavailable("'adb' is not installed.")
          }
          cmdLabel = "adb pull"
          out = try ctx.runHostProcess(
            executable: adb,
            arguments: ["-s", deviceId, "pull", sourcePath, resolvedDest],
            timeoutSeconds: 90)

        case .harmony:
          guard let hdc = ctx.resolveExecutable("hdc") else {
            throw HostMCPToolError.toolUnavailable("'hdc' is not installed.")
          }
          cmdLabel = "hdc file recv"
          out = try ctx.runHostProcess(
            executable: hdc,
            arguments: ["-t", deviceId, "file", "recv", sourcePath, resolvedDest],
            timeoutSeconds: 90)
        }

        if out.timedOut {
          throw HostMCPToolError.timedOut(command: cmdLabel, seconds: 90)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: cmdLabel, exitCode: out.exitCode, stderr: out.combinedText)
        }
        let detail = out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return .text(
          detail.isEmpty ? "Copied '\(sourcePath)' to '\(resolvedDest)'." : detail,
          summary: "Copied \(sourcePath) from \(deviceId)")
      }
    )
  }

  // MARK: - device_uninstall

  private static func deviceUninstallTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .device,
      name: "device_uninstall",
      description: "Uninstall an application from an Android, HarmonyOS, or iOS device.",
      inputSchema: [
        "type": "object",
        "properties": [
          "platform": [
            "type": "string",
            "enum": ["android", "ios", "harmony"],
            "description": "Target device platform.",
          ],
          "device_id": ["type": "string", "description": "Device serial/UDID."],
          "app_id": ["type": "string", "description": "Bundle ID or package name to uninstall."],
        ],
        "required": ["platform", "device_id", "app_id"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        let platform = try Platform.parse(args["platform"]?.stringValue)
        guard let rawId = args["device_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'device_id' is required.")
        }
        let deviceId = try ctx.validateIdentifierToken(rawId, allowSlash: false, allowDot: true)
        guard let rawAppId = args["app_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'app_id' is required.")
        }
        let appId = try ctx.validateIdentifierToken(rawAppId, allowSlash: false, allowDot: true)

        let out: HostProcessOutput
        let cmdLabel: String
        switch platform {
        case .android:
          guard let adb = ctx.resolveExecutable("adb") else {
            throw HostMCPToolError.toolUnavailable("'adb' is not installed.")
          }
          cmdLabel = "adb uninstall"
          out = try ctx.runHostProcess(
            executable: adb, arguments: ["-s", deviceId, "uninstall", appId], timeoutSeconds: 45)
        case .harmony:
          guard let hdc = ctx.resolveExecutable("hdc") else {
            throw HostMCPToolError.toolUnavailable("'hdc' is not installed.")
          }
          cmdLabel = "hdc uninstall"
          out = try ctx.runHostProcess(
            executable: hdc, arguments: ["-t", deviceId, "uninstall", appId], timeoutSeconds: 45)
        case .ios:
          guard let xcrun = ctx.resolveExecutable("xcrun") else {
            throw HostMCPToolError.toolUnavailable("'xcrun' is not installed.")
          }
          cmdLabel = "xcrun devicectl uninstall"
          out = try ctx.runHostProcess(
            executable: xcrun,
            arguments: ["devicectl", "device", "uninstall", "app", "--device", deviceId, appId],
            timeoutSeconds: 60)
        }

        if out.timedOut {
          throw HostMCPToolError.timedOut(command: cmdLabel, seconds: 60)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: cmdLabel, exitCode: out.exitCode, stderr: out.combinedText)
        }
        return .text(
          out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines),
          summary: "Uninstalled \(appId) from \(deviceId)")
      }
    )
  }
}
