import Foundation

/// List prices in USD per million tokens, used for the Monitor's cost estimate.
/// Claude prices: https://platform.claude.com/docs/en/about-claude/pricing (checked 2026-12-24).
struct ModelPricing: Equatable, Sendable {
  let input: Double
  let output: Double
  let cacheRead: Double
  let cacheWrite5m: Double
  let cacheWrite1h: Double

  /// Claude charges 1.25x the input price for a 5-minute cache write and 2x for a 1-hour one.
  private static func claude(_ input: Double, _ output: Double, cacheRead: Double) -> ModelPricing {
    ModelPricing(
      input: input, output: output, cacheRead: cacheRead,
      cacheWrite5m: input * 1.25, cacheWrite1h: input * 2)
  }

  private static func other(
    _ input: Double, _ output: Double, cacheRead: Double, cacheWrite: Double
  ) -> ModelPricing {
    ModelPricing(
      input: input, output: output, cacheRead: cacheRead,
      cacheWrite5m: cacheWrite, cacheWrite1h: cacheWrite)
  }

  /// `promptTokens` is the whole prompt, cached parts included: some models cost more for long ones.
  static func rates(for model: String, promptTokens: Int = 0) -> ModelPricing {
    let lower = model.lowercased()
    // A name without a version, or a version newer than this table, gets the newest known price.
    func version(_ family: String) -> Double {
      claudeVersion(in: lower, family: family) ?? .infinity
    }

    if lower.contains("fable") || lower.contains("mythos") {
      let v = version(lower.contains("fable") ? "fable" : "mythos")
      if v >= 5.2 { return claude(8, 40, cacheRead: 0.2) }
      return claude(10, 50, cacheRead: v >= 5.1 ? 0.25 : 1)
    }
    if lower.contains("opus") {
      let v = version("opus")
      if v >= 5.5 { return claude(4, 20, cacheRead: 0.2) }
      if v >= 4.5 { return claude(5, 25, cacheRead: 0.5) }
      return claude(15, 75, cacheRead: 1.5)
    }
    if lower.contains("haiku") {
      let v = version("haiku")
      if v >= 5.5 {
        return promptTokens > 100_000
          ? claude(0.5, 2.5, cacheRead: 0.05) : claude(0.1, 0.5, cacheRead: 0.01)
      }
      if v >= 4.5 { return claude(1, 5, cacheRead: 0.1) }
      return claude(0.8, 4, cacheRead: 0.08)
    }
    if lower.contains("sonnet") || lower.contains("claude") {
      let v = version("sonnet")
      if v >= 5.5 { return claude(2, 10, cacheRead: 0.1) }
      if v >= 5 { return claude(2, 10, cacheRead: 0.2) }
      return claude(3, 15, cacheRead: 0.3)
    }
    if lower.contains("gpt-5") || lower.contains("o3") || lower.contains("codex") {
      return other(2, 8, cacheRead: 0.5, cacheWrite: 2)
    }
    if lower.contains("gemini") {
      return other(1.25, 10, cacheRead: 0.31, cacheWrite: 1.25)
    }
    return other(2.5, 10, cacheRead: 0.25, cacheWrite: 2.5)
  }

  /// Reads 5.6 from `claude-opus-5-6`, 4.5 from `us.anthropic.claude-opus-4-5-20251101-v1:0`,
  /// 4 from `claude-opus-4-20250514` and 3.5 from `claude-3-5-haiku-20241022`.
  static func claudeVersion(in model: String, family: String) -> Double? {
    let parts = model.lowercased().split { !$0.isLetter && !$0.isNumber }
    guard let index = parts.firstIndex(where: { $0 == family }) else { return nil }
    func number(_ part: Substring) -> Int? { part.count <= 2 ? Int(part) : nil }

    var numbers = parts[(index + 1)...].prefix(2).map(number)
    if numbers.first.flatMap({ $0 }) == nil {
      numbers = parts[..<index].drop { number($0) == nil }.prefix(2).map(number)
    }
    guard let major = numbers.first.flatMap({ $0 }) else { return nil }
    let minor = numbers.count > 1 ? numbers[1] ?? 0 : 0
    return Double(major) + Double(minor) / 10
  }

  func cost(
    input inputTokens: Int, output outputTokens: Int, cacheRead cacheReadTokens: Int,
    cacheWrite5m cacheWrite5mTokens: Int, cacheWrite1h cacheWrite1hTokens: Int
  ) -> Double {
    (Double(inputTokens) * input
      + Double(outputTokens) * output
      + Double(cacheReadTokens) * cacheRead
      + Double(cacheWrite5mTokens) * cacheWrite5m
      + Double(cacheWrite1hTokens) * cacheWrite1h) / 1_000_000
  }
}
