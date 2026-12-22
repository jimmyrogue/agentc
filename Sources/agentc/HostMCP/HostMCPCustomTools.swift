import AgentIsolation
import Foundation

/// Compiles declarative `HostMCPCustomTool` definitions from configuration into
/// validated, zero-shell-interpolation `HostMCPToolDefinition` entries.
enum HostMCPCustomTools {
  private enum ValidationMode: Sendable {
    case token
    case url
    case workspacePath
    case urlOrWorkspacePath
    case text

    init(raw: String?) {
      switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      case "url":
        self = .url
      case "workspace_path":
        self = .workspacePath
      case "url_or_workspace_path":
        self = .urlOrWorkspacePath
      case "text":
        self = .text
      default:
        self = .token
      }
    }
  }

  private static let forbiddenTokenScalars: Set<UnicodeScalar> = Set(
    ";|&$`<>(){}[]\\'\"*?!#~%^".unicodeScalars
  )

  static func tools(
    from declarations: [HostMCPCustomTool],
    reservedNames: Set<String>
  ) -> [HostMCPToolDefinition] {
    var seenNames = reservedNames
    var compiled: [HostMCPToolDefinition] = []
    compiled.reserveCapacity(declarations.count)

    for declaration in declarations {
      guard declaration.effectiveEnabled else { continue }

      let name = declaration.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard isValidToolName(name), seenNames.insert(name).inserted else { continue }

      let command = declaration.command.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !command.isEmpty, !command.contains("\0") else { continue }

      let fixedArgs = declaration.fixedArguments ?? []
      guard !fixedArgs.contains(where: { $0.contains("\0") }) else { continue }

      let parameters = sanitizedParameters(declaration.parameters ?? [])
      let schema = buildInputSchema(from: parameters)
      let readOnly = declaration.readOnly ?? false
      let destructive = declaration.destructive ?? false
      let timeoutSeconds = min(max(declaration.timeoutSeconds ?? 60, 5), 300)
      let group = declaration.effectiveGroup
      let trimmedDescription = declaration.description.trimmingCharacters(in: .whitespacesAndNewlines)
      let description = trimmedDescription.isEmpty ? "Run \(name)." : trimmedDescription

      let definition = HostMCPToolDefinition(
        packName: group,
        packDisplayName: group,
        name: name,
        description: description,
        inputSchema: schema,
        annotations: HostMCPToolAnnotation(
          readOnlyHint: readOnly,
          destructiveHint: destructive,
          idempotentHint: readOnly,
          openWorldHint: !readOnly
        ),
        handler: { ctx, args in
          try execute(
            toolName: name,
            command: command,
            fixedArguments: fixedArgs,
            parameters: parameters,
            timeoutSeconds: timeoutSeconds,
            context: ctx,
            arguments: args
          )
        }
      )
      compiled.append(definition)
    }

    return compiled
  }

  // MARK: - Schema & Boundary Validation

  private static func isValidToolName(_ name: String) -> Bool {
    guard !name.isEmpty else { return false }
    for scalar in name.unicodeScalars {
      let isASCIIAlpha =
        (scalar.value >= 0x41 && scalar.value <= 0x5A)
        || (scalar.value >= 0x61 && scalar.value <= 0x7A)
      let isASCIIDigit = scalar.value >= 0x30 && scalar.value <= 0x39
      if !(isASCIIAlpha || isASCIIDigit || scalar == "_" || scalar == "-") {
        return false
      }
    }
    return true
  }

  private static func sanitizedParameters(
    _ raw: [HostMCPCustomToolParameter]
  ) -> [HostMCPCustomToolParameter] {
    var seen: Set<String> = []
    var result: [HostMCPCustomToolParameter] = []
    result.reserveCapacity(raw.count)
    for var param in raw {
      let name = param.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty, !name.contains("\0"), seen.insert(name).inserted else { continue }
      param.name = name
      result.append(param)
    }
    return result
  }

  private static func buildInputSchema(from parameters: [HostMCPCustomToolParameter]) -> JSONValue {
    var properties: [String: JSONValue] = [:]
    properties.reserveCapacity(parameters.count)
    var required: [JSONValue] = []

    for param in parameters {
      var prop: [String: JSONValue] = [:]
      let allowed = (param.allowedValues ?? []).filter { !$0.isEmpty }

      switch param.type {
      case .string:
        prop["type"] = "string"
        if !allowed.isEmpty {
          prop["enum"] = .array(allowed.map { .string($0) })
        }
      case .integer:
        prop["type"] = "integer"
        if !allowed.isEmpty {
          let intValues = allowed.compactMap { Int($0) }
          if intValues.count == allowed.count {
            prop["enum"] = .array(intValues.map { .int($0) })
          } else {
            prop["enum"] = .array(allowed.map { .string($0) })
          }
        }
      case .boolean:
        prop["type"] = "boolean"
      case .stringArray:
        var itemsSchema: [String: JSONValue] = ["type": "string"]
        if !allowed.isEmpty {
          itemsSchema["enum"] = .array(allowed.map { .string($0) })
        }
        prop["type"] = "array"
        prop["items"] = .object(itemsSchema)
      }

      if let desc = param.description?.trimmingCharacters(in: .whitespacesAndNewlines),
        !desc.isEmpty
      {
        prop["description"] = .string(desc)
      }

      properties[param.name] = .object(prop)
      if param.required == true {
        required.append(.string(param.name))
      }
    }

    var schema: [String: JSONValue] = [
      "type": "object",
      "properties": .object(properties),
      "additionalProperties": false,
    ]
    if !required.isEmpty {
      schema["required"] = .array(required)
    }
    return .object(schema)
  }

  private static func execute(
    toolName: String,
    command: String,
    fixedArguments: [String],
    parameters: [HostMCPCustomToolParameter],
    timeoutSeconds: Int,
    context: HostMCPToolContext,
    arguments: [String: JSONValue]
  ) throws -> HostMCPToolResult {
    guard let executable = context.resolveExecutable(command) else {
      throw HostMCPToolError.toolUnavailable("'\(command)' is not installed.")
    }

    let knownParamNames = Set(parameters.map(\.name))
    for key in arguments.keys.sorted() where !knownParamNames.contains(key) {
      throw HostMCPToolError.invalidArgument("Unknown argument '\(key)'.")
    }

    var argv: [String] = []
    argv.reserveCapacity(fixedArguments.count + parameters.count * 2)
    for fixed in fixedArguments {
      guard !fixed.contains("\0") else {
        throw HostMCPToolError.invalidArgument("Arguments must not contain NUL bytes.")
      }
      argv.append(fixed)
    }

    for param in parameters {
      let rawValue = arguments[param.name]
      if rawValue == nil || rawValue == .null {
        if param.required == true {
          throw HostMCPToolError.invalidArgument("'\(param.name)' is required.")
        }
        continue
      }
      guard let value = rawValue else { continue }

      let flag = try validatedFlag(param.flag, field: param.name)
      let allowed = (param.allowedValues ?? []).filter { !$0.isEmpty }

      switch param.type {
      case .boolean:
        guard let boolVal = value.boolValue else {
          throw HostMCPToolError.invalidArgument("'\(param.name)' must be a boolean.")
        }
        if boolVal, let flag {
          argv.append(flag)
        }

      case .integer:
        guard let intVal = value.intValue else {
          throw HostMCPToolError.invalidArgument("'\(param.name)' must be an integer.")
        }
        let strVal = String(intVal)
        try enforceAllowedValues(strVal, allowed: allowed, field: param.name)
        if let flag {
          argv.append(flag)
        }
        argv.append(strVal)

      case .string:
        guard let strVal = value.stringValue else {
          throw HostMCPToolError.invalidArgument("'\(param.name)' must be a string.")
        }
        let validated = try validateStringValue(
          strVal,
          mode: ValidationMode(raw: param.validation),
          field: param.name,
          context: context
        )
        try enforceAllowedValues(validated, allowed: allowed, field: param.name)
        if let flag {
          argv.append(flag)
        }
        argv.append(validated)

      case .stringArray:
        guard let items = value.stringArrayValue else {
          throw HostMCPToolError.invalidArgument("'\(param.name)' must be an array of strings.")
        }
        let mode = ValidationMode(raw: param.validation)
        var validatedItems: [String] = []
        validatedItems.reserveCapacity(items.count)
        for item in items {
          let validated = try validateStringValue(
            item,
            mode: mode,
            field: param.name,
            context: context
          )
          try enforceAllowedValues(validated, allowed: allowed, field: param.name)
          validatedItems.append(validated)
        }
        if !validatedItems.isEmpty {
          if let flag {
            argv.append(flag)
          }
          argv.append(contentsOf: validatedItems)
        }
      }
    }

    let output = try context.runHostProcess(
      executable: executable,
      arguments: argv,
      timeoutSeconds: TimeInterval(timeoutSeconds)
    )
    if output.timedOut {
      throw HostMCPToolError.timedOut(command: command, seconds: timeoutSeconds)
    }

    var text = output.combinedText
    if output.truncated {
      if !text.isEmpty && !text.hasSuffix("\n") {
        text.append("\n")
      }
      text.append("[output truncated]")
    }

    let isError = output.exitCode != 0
    let summary =
      isError
      ? "\(toolName) failed (exit \(output.exitCode))"
      : "\(toolName) completed"
    return HostMCPToolResult.text(text, isError: isError, summary: summary)
  }

  private static func validatedFlag(_ rawFlag: String?, field: String) throws -> String? {
    guard let rawFlag else { return nil }
    let trimmed = rawFlag.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    guard !trimmed.contains("\0") else {
      throw HostMCPToolError.invalidArgument("Invalid flag for '\(field)'.")
    }
    return trimmed
  }

  private static func enforceAllowedValues(
    _ value: String,
    allowed: [String],
    field: String
  ) throws {
    guard !allowed.isEmpty else { return }
    guard allowed.contains(value) else {
      throw HostMCPToolError.invalidArgument(
        "Invalid value for '\(field)'. Allowed values: \(allowed.joined(separator: ", "))."
      )
    }
  }

  private static func validateStringValue(
    _ value: String,
    mode: ValidationMode,
    field: String,
    context: HostMCPToolContext
  ) throws -> String {
    switch mode {
    case .url:
      return try BrowserCapabilityPack.validateHTTPURL(value).absoluteString

    case .workspacePath:
      return try context.resolveWorkspaceRelativePath(value, mustExist: true)

    case .urlOrWorkspacePath:
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      let lower = trimmed.lowercased()
      if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
        return try BrowserCapabilityPack.validateHTTPURL(trimmed).absoluteString
      }
      if trimmed.contains("://") || lower.hasPrefix("javascript:") || lower.hasPrefix("data:") {
        throw HostMCPToolError.invalidArgument(
          "'\(field)' only permits http://, https://, or a workspace-relative file path."
        )
      }
      return try context.resolveWorkspaceRelativePath(trimmed, mustExist: true)

    case .text:
      guard !value.contains("\0") else {
        throw HostMCPToolError.invalidArgument("'\(field)' must not contain NUL bytes.")
      }
      return value

    case .token:
      return try validateToken(value, field: field)
    }
  }

  private static func validateToken(_ value: String, field: String) throws -> String {
    guard !value.isEmpty else {
      throw HostMCPToolError.invalidArgument("'\(field)' must not be empty.")
    }
    guard !value.hasPrefix("-") else {
      throw HostMCPToolError.invalidArgument("'\(field)' must not start with '-'.")
    }
    for scalar in value.unicodeScalars {
      if scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F {
        throw HostMCPToolError.invalidArgument("'\(field)' contains control characters.")
      }
      if CharacterSet.whitespacesAndNewlines.contains(scalar) {
        throw HostMCPToolError.invalidArgument("'\(field)' must not contain whitespace.")
      }
      if forbiddenTokenScalars.contains(scalar) {
        throw HostMCPToolError.invalidArgument("'\(field)' contains disallowed characters.")
      }
    }
    return value
  }
}
