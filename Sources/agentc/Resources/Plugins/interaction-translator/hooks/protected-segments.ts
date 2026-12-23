import { HTML_LINE_BREAK } from "./protected-text"
import type { protectText } from "./protected-text"
import type { TranslationDirection } from "./languages"

type ProtectedText = ReturnType<typeof protectText>
export type ProtectedField = { protectedText: ProtectedText; field: string }
type Piece = string | { id: number; leading: string; trailing: string; translatedLeading?: string }
type Segment = { id: number; field: string; text: string; inlineBefore: boolean; inlineAfter: boolean; allowEnumerationComma: boolean }
export type ProtectedBatch = { fields: { pieces: Piece[] }[]; segments: Segment[]; prefixes: string[] }
export const SEGMENT_REJECTION_REASONS = ["responseShape", "unknownId", "textType", "empty", "short", "structure", "control", "placeholder", "ellipsis"] as const
export type SegmentRejection = typeof SEGMENT_REJECTION_REASONS[number]
type TextRejection = Exclude<SegmentRejection, "responseShape" | "unknownId">
export type SegmentValidation = {
  expected: number
  observed: number
  missing: number
  duplicate: number
  unexpected: number
  rejected?: Partial<Record<SegmentRejection, number>>
  unresolvedIds?: number[]
}
export const MAX_TEXT_SEGMENTS = 512
const letters = /\p{L}/u
const ellipsisPattern = /(?:[…⋯]|[.．。](?:[ \u00a0\u202f]*[.．。]){2})(?:[ \u00a0\u202f]*[.…⋯．。])*/g
const quotedSpanPattern = /“[^“”\r\n]+”|「[^「」\r\n]+」|『[^『』\r\n]+』|《[^《》\r\n]+》|«[^«»\r\n]+»|"(?=[^\s"])[^"\r\n]*(?<=[^\s"])"|(?<![\p{L}\p{N}])‘[^‘’\r\n]+’(?![\p{L}\p{N}])|(?<![\p{L}\p{N}])'(?=[^\s'])[^'\r\n]*(?<=[^\s'])'(?![\p{L}\p{N}])/gu
const inlineCode = /^`[^`\r\n]+`$/
const strandedArticle = /^([ \t]*(?:[.!?][ \t]+)?)the[ \t]+$/i
// A prefix can contain consecutive markers, such as a quote followed by a
// list marker or a heading followed by a section number.
// Keep pasted horizontal space separators local. Han or kana may also start
// a list item without a space, as in "1.检查".
const spanPrefix = /^[\p{Zs}\t]*(?:(?:#{1,6}|[-+*])[\p{Zs}\t]+|>[\p{Zs}\t]*|\d+[.)](?:[\p{Zs}\t]+|(?=[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}])))+/u

export function hasEllipsis(text: string): boolean { return text.match(ellipsisPattern) !== null }

// Match only local syntax, never protected values. In particular, line endings
// and table pipes must not depend on a model preserving an otherwise empty gap.
// Escaped delimiters stay together so a literal pipe cannot become a table cell.
function structurePattern(): RegExp {
  return new RegExp(String.raw`\r\n|[\r\n\t\u2028\u2029]|\\[\\|*_~]|[|*]|__|~~|${HTML_LINE_BREAK.source}`, "g")
}

export function hasTranslationStructure(text: string): boolean { return structurePattern().test(text) || spanPrefix.test(text) }

function proseSize(text: string): number { return text.replace(/[^\p{L}\p{N}]/gu, "").length }

export function minimumTranslatedProseLength(source: string): number { return Math.ceil(proseSize(source) / 8) }

function hasDisallowedEllipsis(source: string, value: string): boolean {
  const valueEllipses = value.match(ellipsisPattern)?.length ?? 0
  const sourceEllipses = source.match(ellipsisPattern)?.length ?? 0
  if (valueEllipses <= sourceEllipses) return false
  // Quoted partial phrases (e.g. "cherry picked from" -> “从……拣选”) may
  // idiomatically use one ellipsis inside matching quotes. Keep every ellipsis
  // outside prose-bearing quotes strictly bounded by the source.
  let sourceQuotes = 0
  const outsideSource = source.replace(quotedSpanPattern, match => {
    const inner = match.slice(1, -1)
    const innerEllipses = inner.match(ellipsisPattern)?.length ?? 0
    if (innerEllipses <= 1 && letters.test(inner.replace(ellipsisPattern, ""))) {
      sourceQuotes++
      return ""
    }
    return match
  })
  if (sourceQuotes === 0) return true
  let quotedEllipsisSpans = 0
  const outsideValue = value.replace(quotedSpanPattern, match => {
    const inner = match.slice(1, -1)
    const innerEllipses = inner.match(ellipsisPattern)?.length ?? 0
    if (innerEllipses === 1 && letters.test(inner.replace(ellipsisPattern, ""))) {
      quotedEllipsisSpans++
      return ""
    }
    return match
  })
  if (quotedEllipsisSpans === 0 || quotedEllipsisSpans > sourceQuotes) return true
  const outsideValueEllipses = outsideValue.match(ellipsisPattern)?.length ?? 0
  const outsideSourceEllipses = outsideSource.match(ellipsisPattern)?.length ?? 0
  return outsideValueEllipses > outsideSourceEllipses
}

function segmentTextIssue(segment: Segment, value: string): TextRejection | undefined {
  if (!value) return "empty"
  if (hasTranslationStructure(value)) return "structure"
  if (hasDisallowedEllipsis(segment.text, value)) return "ellipsis"
  // A CJK enumeration comma expresses the final conjunction of an inline list.
  if (segment.allowEnumerationComma && value === "、") return undefined
  // English/French -> CJK may contract heavily. This deliberately generous
  // floor catches near-empty summaries, not arbitrary semantic omissions.
  if (proseSize(value) < minimumTranslatedProseLength(segment.text)) return "short"
}

function removeInlineEllipses(segment: Segment, value: string): string {
  // Preserve source ellipses and only remove placeholders at the exact edge
  // where an existing inline code value will be restored in the same clause.
  if (hasEllipsis(segment.text)) return value
  const before = segment.inlineBefore && /^[\p{L}\p{N}]/u.test(segment.text)
  const after = segment.inlineAfter && /[\p{L}\p{N}]$/u.test(segment.text)
  if (!before && !after) return value
  return value.replace(ellipsisPattern, (run: string, index: number) => {
    if ((before && index === 0) || (after && index + run.length === value.length)) return ""
    return run
  }).trim()
}

export function prepareProtectedBatch(fields: readonly ProtectedField[], direction?: TranslationDirection): ProtectedBatch | undefined {
  const plan: ProtectedBatch = { fields: [], segments: [], prefixes: [] }
  const englishToCjk = direction?.source === "en" && (direction.target === "cn" || direction.target === "jp")
  const latinTarget = direction?.target === "en" || direction?.target === "fr"
  for (const source of fields) {
    const p = source.protectedText
    if (!p.prefix) return undefined
    plan.prefixes.push(p.prefix)
    const escaped = p.prefix.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    const regex = new RegExp(escaped + "(0|[1-9]\\d*)__", "g")
    const gaps: string[] = []
    const keeps: string[] = []
    let cursor = 0
    let match: RegExpExecArray | null
    while ((match = regex.exec(p.text)) !== null) {
      const value = p.values[Number(match[1])]
      if (value === undefined) return undefined
      gaps.push(p.text.slice(cursor, match.index))
      keeps.push(value)
      cursor = regex.lastIndex
    }
    gaps.push(p.text.slice(cursor))
    if (keeps.length !== p.values.length) return undefined
    const translate = gaps.some(gap => letters.test(gap))
    const pieces: Piece[] = []
    for (const [gap, raw] of gaps.entries()) {
      const kept = keeps[gap]
      const inlineAfter = kept !== undefined && inlineCode.test(kept)
      const mayOmitArticle = englishToCjk && inlineAfter
      // Recognize a whole gap before splitting tabs so sentence punctuation
      // and its spacing stay local, as in "name. The [inline code] ...".
      const articleBoundary = mayOmitArticle ? strandedArticle.exec(raw)?.[1] : undefined
      if (articleBoundary !== undefined) pieces.push(articleBoundary)
      else if (!translate) pieces.push(raw)
      else {
        const inlineBefore = inlineCode.test(keeps[gap - 1] ?? "")
        let offset = 0
        const addText = (span: string, atEnd: boolean): boolean => {
          // A numbered heading can begin inside emphasis, e.g. **1. Title**.
          // Identify prefixes after every local delimiter, not just raw lines.
          const prefix = spanPrefix.exec(span)?.[0]
          if (prefix) { pieces.push(prefix); span = span.slice(prefix.length) }
          // Also handle articles at the start of a heading, emphasis or cell.
          const boundary = atEnd && mayOmitArticle ? strandedArticle.exec(span)?.[1] : undefined
          if (boundary !== undefined) { pieces.push(boundary); return true }
          const leading = /^\s*/u.exec(span)?.[0] ?? ""
          const rest = span.slice(leading.length)
          const trailing = /\s*$/u.exec(rest)?.[0] ?? ""
          const text = rest.slice(0, rest.length - trailing.length)
          // Numeric cells, standalone counts, punctuation and table rules
          // are already usable as written and never need model records.
          if (!letters.test(text)) { pieces.push(span); return true }
          if (plan.segments.length >= MAX_TEXT_SEGMENTS) return false
          const id = plan.segments.length
          const before = inlineBefore && offset === 0 && !prefix
          const after = inlineAfter && atEnd
          const allowEnumerationComma = englishToCjk && before && after && /^(?:, *)?and$/i.test(text)
            && /^[ \t]*,[ \t]*$/.test(gaps[gap - 1] ?? "") && inlineCode.test(keeps[gap - 2] ?? "")
          plan.segments.push({
            id, field: source.field, text, inlineBefore: before, inlineAfter: after, allowEnumerationComma,
          })
          const translatedLeading = latinTarget && prefix && /\d[.)]$/.test(prefix) ? " " : undefined
          pieces.push({ id, leading, trailing, translatedLeading })
          return true
        }
        for (const token of raw.matchAll(structurePattern())) {
          if (!addText(raw.slice(offset, token.index), false)) return undefined
          pieces.push(token[0])
          offset = token.index + token[0].length
        }
        if (!addText(raw.slice(offset), true)) return undefined
      }
      if (kept !== undefined) pieces.push(kept)
    }
    plan.fields.push({ pieces })
  }
  return plan
}

export function segmentRequest(plan: ProtectedBatch, ids = plan.segments.map(s => s.id)): string {
  const rows = ids.flatMap(id => {
    const segment = plan.segments[id]
    if (!segment) return []
    return [{ id, field: segment.field, text: segment.text }]
  })
  // Present large batches independently so the model cannot treat adjacent
  // records as a sentence and move a phrase across locally retained code.
  // Stable integer mixing makes requests reproducible; IDs alone own assembly.
  if (rows.length >= 8) rows.sort((a, b) => (Math.imul(a.id + 1, 0x9e3779b1) >>> 0) - (Math.imul(b.id + 1, 0x9e3779b1) >>> 0))
  return JSON.stringify(rows)
}

const segmentObjectStart = /\s*"(?:id|field|text)"\s*:/y

function extractJsonContainer(trimmed: string): string | undefined {
  const inlineFence = /```(?:json)?[ \t]*\r?\n([\s\S]*?)\r?\n[ \t]*```/i.exec(trimmed)
  if (inlineFence?.[1]) return inlineFence[1]
  const arrayStart = trimmed.indexOf("[")
  const arrayEnd = trimmed.lastIndexOf("]")
  if (arrayStart !== -1 && arrayEnd > arrayStart && (arrayStart > 0 || arrayEnd < trimmed.length - 1)) {
    return trimmed.slice(arrayStart, arrayEnd + 1)
  }
  const objectStart = trimmed.indexOf("{")
  const objectEnd = trimmed.lastIndexOf("}")
  if (objectStart !== -1 && objectEnd > objectStart && (objectStart > 0 || objectEnd < trimmed.length - 1)) {
    return trimmed.slice(objectStart, objectEnd + 1)
  }
  return undefined
}

function findJsonObjectEnd(source: string, start: number, maxScan: number): { end: number; scanned: number } {
  let depth = 0
  let inString = false
  let escaped = false
  const limit = Math.min(source.length, start + maxScan)
  for (let idx = start; idx < limit; idx++) {
    const ch = source[idx]!
    if (inString) {
      if (escaped) { escaped = false; continue }
      if (ch === "\\") { escaped = true; continue }
      if (ch === '"') { inString = false; continue }
      // Raw line breaks are illegal inside JSON string literals; abort early so
      // an odd quote in one broken record cannot scan through the rest of the payload.
      if (ch === "\n" || ch === "\r") return { end: -1, scanned: idx - start + 1 }
    } else {
      if (ch === '"') { inString = true; continue }
      if (ch === "{") { depth++; continue }
      if (ch === "}") {
        depth--
        if (depth === 0) return { end: idx, scanned: idx - start + 1 }
      }
    }
  }
  return { end: -1, scanned: limit - start }
}

function extractValidSegmentObjects(source: string): unknown[] {
  const recovered: unknown[] = []
  let remainingBudget = Math.max(source.length * 8, 524_288)
  let index = source.indexOf("{")
  while (index !== -1 && remainingBudget > 0) {
    segmentObjectStart.lastIndex = index + 1
    if (!segmentObjectStart.test(source)) {
      index = source.indexOf("{", index + 1)
      continue
    }
    const { end, scanned } = findJsonObjectEnd(source, index, remainingBudget)
    remainingBudget -= scanned
    if (end !== -1) {
      try {
        const candidate: unknown = JSON.parse(source.slice(index, end + 1))
        if (typeof candidate === "object" && candidate !== null && !Array.isArray(candidate) && "id" in candidate) {
          recovered.push(candidate)
          index = source.indexOf("{", end + 1)
          continue
        }
      } catch { /* Broken record; advance to the next candidate object start. */ }
    }
    index = source.indexOf("{", index + 1)
  }
  return recovered
}

export function parseSegmentResponse(text: string, plan: ProtectedBatch, ids = plan.segments.map(s => s.id), repairEllipses?: ReadonlySet<number>) {
  const expected = new Set(ids)
  const values = new Map<number, string>()
  const conflicts = new Set<number>()
  const seen = new Set<number>()
  const issues = new Map<number, TextRejection>()
  const validation: SegmentValidation = { expected: expected.size, observed: 0, missing: expected.size, duplicate: 0, unexpected: 0 }
  const reject = (issue: SegmentRejection) => {
    validation.unexpected++
    const counts = validation.rejected ??= {}
    counts[issue] = (counts[issue] ?? 0) + 1
  }
  let rows: unknown
  let salvaged = false
  const trimmed = text.trim()
  const fenced = /^```(?:json)?[ \t]*\r?\n([\s\S]*)\r?\n```$/i.exec(trimmed)
  try { rows = JSON.parse(fenced?.[1] ?? trimmed) } catch { /* Try recovery below. */ }
  if (rows === undefined) {
    const unwrapped = extractJsonContainer(trimmed)
    if (unwrapped !== undefined) {
      try { rows = JSON.parse(unwrapped) } catch { /* Fall through to per-object salvage. */ }
    }
  }
  if (typeof rows === "object" && rows !== null && "segments" in rows && Object.keys(rows).length === 1) rows = rows.segments
  if (!Array.isArray(rows)) {
    const recovered = extractValidSegmentObjects(fenced?.[1] ?? trimmed)
    if (!recovered.length) { reject("responseShape"); return { values, validation, issues } }
    rows = recovered
    salvaged = true
  }
  validation.observed = rows.length
  for (const row of rows as unknown[]) {
    if (typeof row !== "object" || row === null || !("id" in row) || typeof row.id !== "number" || !Number.isSafeInteger(row.id) || !expected.has(row.id)) {
      reject("unknownId")
      continue
    }
    const id = row.id
    if (seen.has(id)) validation.duplicate++
    seen.add(id)
    const rawText = "text" in row && typeof row.text === "string" ? row.text : undefined
    const segment = plan.segments[id]
    if (!segment) { reject("unknownId"); continue }
    let value = rawText?.trim() ?? ""
    let issue: TextRejection | undefined
    if (rawText === undefined) issue = "textType"
    else if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]/.test(rawText)) issue = "control"
    else if (plan.prefixes.some(prefix => rawText.includes(prefix))) issue = "placeholder"
    else issue = segmentTextIssue(segment, value)
    if (issue === "ellipsis" && repairEllipses?.has(id)) {
      const cleaned = removeInlineEllipses(segment, value)
      if (cleaned !== value && !segmentTextIssue(segment, cleaned)) {
        value = cleaned
        issue = undefined
      }
    }
    if (issue) {
      reject(issue)
      issues.set(id, issue)
      conflicts.add(id)
      values.delete(id)
      continue
    }
    if (conflicts.has(id)) continue
    if (values.has(id) && values.get(id) !== value) { conflicts.add(id); values.delete(id) }
    else values.set(id, value)
  }
  validation.missing = ids.filter(id => !values.has(id)).length
  if (salvaged && validation.missing > 0) reject("responseShape")
  return { values, validation, issues }
}

export function unresolvedSegments(plan: ProtectedBatch, values: ReadonlyMap<number, string>): number[] {
  return plan.segments.filter(segment => segmentTextIssue(segment, values.get(segment.id)?.trim() ?? "")).map(segment => segment.id)
}

export function assembleProtectedBatch(plan: ProtectedBatch, values: ReadonlyMap<number, string>, useOriginalForMissing = false): string[] | undefined {
  const unresolved = unresolvedSegments(plan, values)
  if (unresolved.length && !useOriginalForMissing) return undefined
  const missing = unresolved.length ? new Set(unresolved) : undefined
  return plan.fields.map(field => field.pieces.map(piece => {
    if (typeof piece === "string") return piece
    const useSource = missing?.has(piece.id)
    const text = (useSource ? plan.segments[piece.id]?.text : values.get(piece.id)) ?? ""
    const leading = useSource ? piece.leading : (piece.translatedLeading ?? piece.leading)
    return leading + text + piece.trailing
  }).join(""))
}
