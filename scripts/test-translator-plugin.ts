import { describe, expect, test } from "bun:test"
import { protectText } from "../Sources/agentc/Resources/Plugins/interaction-translator/hooks/protected-text"
import {
  assembleProtectedBatch,
  parseSegmentResponse,
  prepareProtectedBatch,
  unresolvedSegments,
} from "../Sources/agentc/Resources/Plugins/interaction-translator/hooks/protected-segments"
import { translateProtectedText } from "../Sources/agentc/Resources/Plugins/interaction-translator/hooks/segmented-translation"
import type { EngineInterface, PluginOptions } from "../Sources/agentc/Resources/Plugins/interaction-translator/types"

const INCIDENT_SOURCE = `The freeze is fixed. I reproduced it on your phone with the old build, and the same steps work on the new one.

**Cause (confirmed):** each time StarPause comes to the foreground, AppGallery briefly attaches an invisible system dialog to it. For about 0.5–1 second, HarmonyOS refuses to add any new page to the window. If the share page opened in that gap, it was silently dropped after the interface had already been hidden. The old build logged \`Current Node(id: 0) is prohibited add child(tag ModalPage)\`, and the screen matched your screenshot.

**Fix:** the share page now lives inside the app's own view, so the system can't drop it. The back gesture closes it, or cancels the share if the page hasn't opened yet.

Testing also caught a flaw in my first version: after cancelling, the constellation stayed too low, with its Share button behind the drawer. That's fixed too.

| Check on your phone | Result |
|---|---|
| Timing that froze the old build | Page opened in all 4 runs (3 on my first version, 1 on the final build) |
| System back and on-screen back button | Passed |
| Cancelling right after tapping Share, then sharing again | Passed |
| Swiping between cards, with no touches reaching the sky | Passed |
| Share sheet opens with the right image | Passed; nothing was sent |

The debug build and \`check:rules\` also pass. I didn't test the save-to-gallery button or run the local unit tests, and I added no new test because this depends on system timing.

**On your phone:** the fixed debug build is now installed over the old one, and your stars are intact.

**Still at risk:** the sky photo page and the focus summary open the same way and also hide the interface first, so they could freeze like this too. I'd fix those next. The glass star showcase, badge showcase, star rules, rest day picker and FAQ image viewer use the same mechanism as well.

Nothing is committed yet. Want me to commit this fix to \`develop\` locally, without pushing?`

// Exact malformed output captured from tongyi-xiaomi-analysis-flash:
// id=3 drops `:"` after `"text"`, producing an odd number of quotes in the middle of the array.
const INCIDENT_REJECTED = `[{"id":12,"field":"prose","text":"通过"},{"id":25,"field":"prose","text":"尚未提交。要我先把这个修复提交到"}, {"id":4,"field":"prose","text":"修复："}, {"id":17,"field":"prose","text":"分享面板打开时显示正确的图片"}, {"id":9,"field":"prose","text":"导致旧版本构建冻结的时机问题"}, {"id":22,"field":"prose","text":"修复后的调试版本已覆盖旧版本，您的星标数据完好无损。"}, {"id":1,"field":"prose","text":"原因（已确认）："}, {"id":14,"field":"prose","text":"通过"}, {"id":6,"field":"prose","text":"测试还发现我第一版的一个缺陷：取消后星座位置过低，其分享按钮被抽屉遮挡。该问题也已修复。"}, {"id":19,"field":"prose","text":"调试版本和"}, {"id":11,"field":"prose","text":"系统返回键与屏幕内返回按钮"}, {"id":24,"field":"prose","text":"天空照片页面与焦点摘要的打开方式相同，也会先隐藏界面，因此也可能出现此类冻结。我接下来会修复它们。玻璃星展示、徽章展示、星规则、休息日选择器和 FAQ 图片查看器也使用相同的机制。"}, {"id":3,"field":"prose","text"，并且屏幕与您的截图一致。"}, {"id":16,"field":"prose","text":"通过"}, {"id":8,"field":"prose","text":"结果"}, {"id":21,"field":"prose","text":"在您的手机上："}, {"id":0,"field":"prose","text":"冻结问题已修复。我用旧版本在您的手机上复现了该问题，而在新版本中按相同步骤操作则正常。"}, {"id":13,"field":"prose","text":"点击分享后立即取消，然后再次分享"}, {"id":26,"field":"prose","text":"仅在本地提交，不推送？"}, {"id":5,"field":"prose","text":"分享页面现在位于应用自身的视图内，因此系统不会将其丢弃。手势返回会关闭该页面；若页面尚未打开，则取消分享。"}, {"id":18,"field":"prose","text":"通过；未发送任何内容"}, {"id":10,"field":"prose","text":"4 次运行均成功打开页面（第一版 3 次，最终版本 1 次）"}, {"id":23,"field":"prose","text":"仍存在风险："}, {"id":2,"field":"prose","text":"每次 StarPause 进入前台时，AppGallery 会短暂附加一个不可见的系统对话框。在约 0.5–1 秒内，HarmonyOS 拒绝向窗口添加任何新页面。若分享页面恰在此间隙打开，则在界面已隐藏后被静默丢弃。旧版本日志显示"}, {"id":15,"field":"prose","text":"在卡片间滑动，且无触摸事件到达天空区域"}, {"id":7,"field":"prose","text":"请在您的手机上检查"}, {"id":20,"field":"prose","text":"也通过。我未测试保存到相册按钮，也未运行本地单元测试；由于该问题依赖系统时序，因此未新增测试。"}]`

type MockCall = {
  argv: string[]
  stdin?: string
  timeoutMs?: number
  payload?: { action?: string; systemPrompt?: string; text?: string; maxTokens?: number }
}

function createMockEngine(
  responder: (call: MockCall, index: number) => { exitCode?: number; stdout: string },
  clockSteps: number[] = [1000, 2000, 3000, 4000, 5000, 6000],
) {
  const calls: MockCall[] = []
  let clockIndex = 0
  const engine = {
    plugin: { root: "/tmp/mock-plugin", name: "agentc-translator" },
    clock: {
      now: async () => clockSteps[Math.min(clockIndex++, clockSteps.length - 1)]!,
    },
    env: { get: async () => undefined },
    config: { list: async () => [] },
    fs: {
      exists: async () => true,
      read: async () => "",
    },
    session: { cwd: async () => "/tmp" },
    process: {
      run: async (argv: string[], opts?: { stdin?: string; timeoutMs?: number }) => {
        let payload: MockCall["payload"]
        if (opts?.stdin && argv[0]?.includes("agentc-translator")) {
          try { payload = JSON.parse(opts.stdin) } catch { /* non-JSON stdin */ }
        }
        const call: MockCall = { argv, stdin: opts?.stdin, timeoutMs: opts?.timeoutMs, payload }
        const index = calls.length
        calls.push(call)
        const reply = responder(call, index)
        return {
          exitCode: reply.exitCode ?? 0,
          stdout: reply.stdout,
          stderr: "",
          isStdoutTruncated: false,
        }
      },
    },
  } as unknown as EngineInterface
  return { engine, calls }
}

function hostBridgeOptions(timeoutSeconds = 60): PluginOptions {
  return {
    backend: "host-bridge",
    agentc_bridge_path: "/usr/local/bin/agentc-translator",
    agentc_model_label: "tongyi-xiaomi-analysis-flash",
    agentc_timeout_seconds: timeoutSeconds,
  }
}

describe("parseSegmentResponse JSON salvage", () => {
  test("salvages 26/27 segments from the exact incident payload despite odd-quote break at id=3", () => {
    const protectedText = protectText(INCIDENT_SOURCE)
    const plan = prepareProtectedBatch([{ protectedText, field: "prose" }], { source: "en", target: "cn" })!
    expect(plan.segments.length).toBe(27)

    const parsed = parseSegmentResponse(INCIDENT_REJECTED, plan)
    expect(parsed.values.size).toBe(26)
    expect(unresolvedSegments(plan, parsed.values)).toEqual([3])
    expect(parsed.validation.observed).toBe(26)
    expect(parsed.validation.missing).toBe(1)
    expect(parsed.validation.rejected?.responseShape).toBe(1)

    // Objects both before and after the odd-quote broken object (id=3) are intact.
    expect(parsed.values.get(12)).toBe("通过")
    expect(parsed.values.get(24)).toContain("天空照片页面与焦点摘要")
    expect(parsed.values.get(16)).toBe("通过")
    expect(parsed.values.get(0)).toContain("冻结问题已修复")
    expect(parsed.values.get(20)).toContain("也通过")
  })

  test("recovers trailing commas, prose wrappers, and fenced JSON with zero missing segments", () => {
    const protectedText = protectText("Hello `world` today.")
    const plan = prepareProtectedBatch([{ protectedText, field: "prose" }], { source: "en", target: "cn" })!
    expect(plan.segments.length).toBe(2)

    for (const raw of [
      `[{"id":0,"text":"你好"},{"id":1,"text":"今天。"},]`,
      `Here is the JSON:\n[{"id":0,"text":"你好"},{"id":1,"text":"今天。"}]\nDone.`,
      `Sure:\n\`\`\`json\n[{"id":0,"text":"你好"},{"id":1,"text":"今天。"}]\n\`\`\`\nHope this helps.`,
      `{"id":0,"text":"你好"}\n{"id":1,"text":"今天。"}`,
    ]) {
      const parsed = parseSegmentResponse(raw, plan)
      expect(parsed.values.size).toBe(2)
      expect(parsed.validation.missing).toBe(0)
      expect(parsed.validation.rejected).toBeUndefined()
      expect(assembleProtectedBatch(plan, parsed.values)).toEqual(["你好 `world` 今天。"])
    }
  })

  test("salvages valid objects inside a malformed {\"segments\": [...]} wrapper and handles braces in text", () => {
    const protectedText = protectText("Use `foo` with template.\nThen run `bar`.")
    const plan = prepareProtectedBatch([{ protectedText, field: "prose" }], { source: "en", target: "cn" })!
    expect(plan.segments.length).toBe(3)

    const raw = `{"segments":[{"id":0,"text":"使用 {模板}"},{"id":1,"text"，带有 "未转义" 引号"},{"id":2,"text":"然后运行"}]}`
    const parsed = parseSegmentResponse(raw, plan)
    expect(parsed.values.get(0)).toBe("使用 {模板}")
    expect(parsed.values.get(2)).toBe("然后运行")
    expect(unresolvedSegments(plan, parsed.values)).toEqual([1])
    expect(parsed.validation.rejected?.responseShape).toBe(1)
  })

  test("still rejects conflicting duplicate IDs and completely non-JSON garbage", () => {
    const protectedText = protectText("First `a` second.")
    const plan = prepareProtectedBatch([{ protectedText, field: "prose" }], { source: "en", target: "cn" })!

    const garbage = parseSegmentResponse("Sorry, I cannot translate this.", plan)
    expect(garbage.values.size).toBe(0)
    expect(garbage.validation.rejected?.responseShape).toBe(1)

    const conflict = parseSegmentResponse(
      `[{"id":0,"text":"第一"},{"id":0,"text":"冲突"}, {"id":1,"text"，坏了"}]`,
      plan,
    )
    expect(conflict.values.has(0)).toBe(false)
    expect(conflict.values.has(1)).toBe(false)
    expect(conflict.validation.rejected?.responseShape).toBe(1)
  })
})

describe("translateProtectedText host-bridge recovery", () => {
  test("recovers exact 27-segment incident in 2 calls via salvage + plain-text repair of id=3", async () => {
    const protectedText = protectText(INCIDENT_SOURCE)
    const { engine, calls } = createMockEngine((call, index) => {
      if (index === 0) {
        return { stdout: JSON.stringify({ ok: true, text: INCIDENT_REJECTED }) }
      }
      // Second call must be plain-text single-segment repair for id=3 only.
      return { stdout: JSON.stringify({ ok: true, text: "，并且屏幕与您的截图一致。" }) }
    })

    const result = await translateProtectedText(
      engine,
      hostBridgeOptions(),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      8192,
      new AbortController().signal,
      { source: "en", target: "cn" },
      { includePartial: true },
    )

    expect("text" in result).toBe(true)
    if (!("text" in result)) return
    expect(calls.length).toBe(2)
    expect(calls[1]!.payload?.text).toBe(", and the screen matched your screenshot.")
    expect(calls[1]!.payload?.systemPrompt).toContain("plain text on one line")
    expect(calls[1]!.payload?.systemPrompt).not.toContain("JSON array")
    expect(result.text).toContain("`Current Node(id: 0) is prohibited add child(tag ModalPage)`，并且屏幕与您的截图一致。")
    expect(result.text).toContain("`check:rules`")
    expect(result.text).toContain("`develop`")
    expect(result.text).toContain("| 请在您的手机上检查 | 结果 |")
  })

  test("retries 2 broken segments with JSON guidance, then falls back to plain-text per remaining segment", async () => {
    const protectedText = protectText("Alpha `c1` beta `c2` gamma.")
    const { engine, calls } = createMockEngine((_call, index) => {
      if (index === 0) {
        // id=0 valid, id=1 and id=2 broken JSON
        return {
          stdout: JSON.stringify({
            ok: true,
            text: `[{"id":0,"text":"甲"},{"id":1,"text"，乙"},{"id":2,"text"，丙"}]`,
          }),
        }
      }
      if (index === 1) {
        // Retry still breaks both in JSON
        return {
          stdout: JSON.stringify({
            ok: true,
            text: `[{"id":1,"text"，乙"},{"id":2,"text"，丙"}]`,
          }),
        }
      }
      if (index === 2) return { stdout: JSON.stringify({ ok: true, text: "乙" }) }
      return { stdout: JSON.stringify({ ok: true, text: "丙。" }) }
    })

    const result = await translateProtectedText(
      engine,
      hostBridgeOptions(),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )

    expect("text" in result).toBe(true)
    if (!("text" in result)) return
    expect(calls.length).toBe(4)
    expect(calls[1]!.payload?.systemPrompt).toContain("valid JSON")
    expect(calls[1]!.payload?.text).toContain('"id":1')
    expect(calls[1]!.payload?.text).toContain('"id":2')
    expect(calls[1]!.payload?.text).not.toContain('"id":0')
    expect(calls[2]!.payload?.text).toBe("beta")
    expect(calls[3]!.payload?.text).toBe("gamma.")
    expect(result.text).toBe("甲 `c1` 乙 `c2` 丙。")
  })

  test("stops after 2 attempts when model repeatedly returns unparseable non-JSON for >2 segments", async () => {
    const protectedText = protectText("Alpha `c1` beta `c2` gamma.")
    const { engine, calls } = createMockEngine(() => ({
      stdout: JSON.stringify({ ok: true, text: "Totally not JSON at all." }),
    }))

    const result = await translateProtectedText(
      engine,
      hostBridgeOptions(),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )

    expect("drop" in result).toBe(true)
    expect(calls.length).toBe(2)
    expect(calls[1]!.payload?.systemPrompt).toContain("valid JSON")
  })

  test("enforces host-bridge timeout budget across retries and reduces remaining timeoutMs", async () => {
    const protectedText = protectText("Alpha `c1` beta.")
    const { engine, calls } = createMockEngine(
      () => ({ stdout: JSON.stringify({ ok: true, text: `[{"id":0,"text":"甲"},{"id":1,"text"，乙"}]` }) }),
      [1000, 1000, 62_000],
    )

    const result = await translateProtectedText(
      engine,
      hostBridgeOptions(60),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )

    expect("drop" in result).toBe(true)
    if ("drop" in result) {
      expect(result.failure).toEqual({ kind: "timeout", seconds: 60 })
    }
    expect(calls.length).toBe(1)

    // When time remains, attempt 1 passes the reduced remainingMs budget to host-bridge.
    const { engine: engine2, calls: calls2 } = createMockEngine(
      (_call, index) => ({
        stdout: JSON.stringify({
          ok: true,
          text: index === 0 ? `[{"id":0,"text":"甲"},{"id":1,"text"，乙"}]` : "乙。",
        }),
      }),
      [1000, 1000, 16_000, 16_000],
    )
    const okResult = await translateProtectedText(
      engine2,
      hostBridgeOptions(60),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )
    expect("text" in okResult).toBe(true)
    expect(calls2.length).toBe(2)
    expect(calls2[1]!.payload.timeoutMs).toBe(45_000)
    expect(calls2[1]!.timeoutMs).toBe(48_000)
  })

  test("falls back immediately to plain text when a single-segment batch returns invalid JSON", async () => {
    const protectedText = protectText("Run `npm test`")
    const { engine, calls } = createMockEngine((_call, index) => ({
      stdout: JSON.stringify({
        ok: true,
        text: index === 0 ? `[{"id":0,"text"，运行"}]` : "运行",
      }),
    }))

    const result = await translateProtectedText(
      engine,
      hostBridgeOptions(),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )

    expect(result).toEqual({ text: "运行 `npm test`" })
    expect(calls.length).toBe(2)
    expect(calls[1]!.payload?.text).toBe("Run")
    expect(calls[1]!.payload?.systemPrompt).toContain("plain text on one line")
  })

  test("continues repairing on host-bridge when attempt 1 makes forward progress on >2 segments", async () => {
    const protectedText = protectText("One `a` two `b` three `c` four.")
    const { engine, calls } = createMockEngine((_call, index) => {
      if (index === 0) {
        return {
          stdout: JSON.stringify({
            ok: true,
            text: `[{"id":0,"text":"一"},{"id":1,"text"，二"},{"id":2,"text"，三"},{"id":3,"text"，四"}]`,
          }),
        }
      }
      if (index === 1) {
        // Attempt 1 resolves 1 and 2, leaves 3 broken
        return {
          stdout: JSON.stringify({
            ok: true,
            text: `[{"id":1,"text":"二"},{"id":2,"text":"三"},{"id":3,"text"，四"}]`,
          }),
        }
      }
      return { stdout: JSON.stringify({ ok: true, text: "四。" }) }
    })

    const result = await translateProtectedText(
      engine,
      hostBridgeOptions(),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )

    expect(result).toEqual({ text: "一 `a` 二 `b` 三 `c` 四。" })
    expect(calls.length).toBe(3)
    expect(calls[2]!.payload?.text).toBe("four.")
  })

  test("preserves codex-cli schema repair behavior for multi-segment responseShape and ellipsis", async () => {
    const protectedText = protectText("First `a` second `b` third.")
    const { engine, calls } = createMockEngine((_call, index) => {
      if (index === 0) return { stdout: "not json at all" }
      if (index === 1) return { stdout: JSON.stringify({ segments: [{ id: 0, text: "第一" }, { id: 1, text: "第二…" }, { id: 2, text: "第三。" }] }) }
      return { stdout: JSON.stringify({ segments: [{ id: 1, text: "第二" }] }) }
    })

    const codexOpts: PluginOptions = {
      backend: "codex-cli",
      codex_timeout_seconds: 120,
    }
    const result = await translateProtectedText(
      engine,
      codexOpts,
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )

    expect(result).toEqual({ text: "第一 `a` 第二 `b` 第三。" })
    expect(calls.length).toBe(3)
    expect(calls[1]!.argv).toContain("/tmp/mock-plugin/hooks/translation-segments.schema.json")
    expect(calls[2]!.argv).toContain("/tmp/mock-plugin/hooks/translation-segments-no-ellipsis.schema.json")
  })
})

const QUOTED_ELLIPSIS_INCIDENT_SOURCE = `I pushed \`release/ios-1.1.15\` to \`origin\`, now at \`08484dda9\`. That push should start the Xcode Cloud TestFlight build, but I haven't checked that it did.

**Added to the release**
- \`9c9d3b52a\` \`fix(ios): avoid iPadOS 27 numberpad popover dismissal crash\`
- \`08484dda9\` \`perf(ios): skip Sun shading that cannot reach the sky\`

**Passed**
- Release configuration device build of \`testOffScreen\`, without code signing
- \`check:rules\`: all 34 rules

**Failed**
- None

**Not run**
- **E2E:** \`test:ios:e2e:device\` and \`test:ios:e2e:matrix\`. The iOS guide requires both before a TestFlight build, so run them, or explain why they were skipped, before you ship this one.
- **Unit tests:** this includes the new \`KeyboardDismissalStateTests\` that came with the crash fix.
- **On a device:** nobody has checked the iPad keyboard fix or the sky's appearance on this branch. The shader change is meant to look identical, so compare the sky at sunrise or sunset, midday and deep night.

\`develop\` still has 13 unpushed commits, including the original shader commit \`80428497d\`. If you rebase \`develop\` again before pushing it, that hash will change and the "cherry picked from" note on the release branch will point to a commit that's no longer on \`develop\`.`

describe("quoted-phrase ellipsis validation and host-bridge ellipsis retries", () => {
  test("accepts idiomatic ellipsis inside a translated quoted partial phrase from the exact incident report", () => {
    const protectedText = protectText(QUOTED_ELLIPSIS_INCIDENT_SOURCE)
    const plan = prepareProtectedBatch([{ protectedText, field: "prose" }], { source: "en", target: "cn" })!
    expect(plan.segments.length).toBe(23)

    const translated22 = "再次推送前，该哈希值会发生变化，发布分支上的“从……拣选”注释将指向一个已不在该分支上的提交"
    const parsed = parseSegmentResponse(
      JSON.stringify([{ id: 22, text: translated22 }]),
      plan,
      [22],
    )
    expect(parsed.values.get(22)).toBe(translated22)
    expect(parsed.validation.missing).toBe(0)
    expect(parsed.validation.rejected).toBeUndefined()
  })

  test("handles quoted-phrase ellipsis edge cases while still rejecting unquoted or fake placeholders", () => {
    const check = (source: string, translated: string, repairEllipses?: ReadonlySet<number>) => {
      const protectedText = protectText(source)
      const plan = prepareProtectedBatch([{ protectedText, field: "prose" }], { source: "en", target: "cn" })!
      return parseSegmentResponse(JSON.stringify([{ id: 0, text: translated }]), plan, [0], repairEllipses)
    }

    // Valid quoted-phrase ellipses across quote styles
    expect(check(`The 'cherry picked from' note on \`dev\``, `“从……拣选”注释位于`).validation.rejected).toBeUndefined()
    expect(check(`The "cherry picked from" note on \`dev\``, `「从……拣选」注释位于`).validation.rejected).toBeUndefined()
    expect(check(`The "cherry picked from" note on \`dev\``, `"从……拣选"注释位于`).validation.rejected).toBeUndefined()
    expect(check(`Shows "loading..." and "cherry picked from" in \`dev\``, `显示“加载中……”和“从……拣选”位于`).validation.rejected).toBeUndefined()

    // Still reject unquoted placeholders, fabricated quotes, bare ellipses, contractions, and extra outer ellipses
    expect(check(`\`a\` is missing, it returns \`b\``, `如果……缺失，则返回`).validation.rejected?.ellipsis).toBe(1)
    expect(check(`\`a\` is missing, it returns \`b\``, `“如果……缺失，则返回”`).validation.rejected?.ellipsis).toBe(1)
    expect(check(`I haven't checked that it's fixed on \`dev\``, `我还没检查它已修复……`).validation.rejected?.ellipsis).toBe(1)
    expect(check(`The "cherry picked from" note on \`dev\``, `“……”注释位于`).validation.rejected?.ellipsis).toBe(1)
    expect(check(`Shows "foo" and "bar" in \`dev\``, `显示“foo”……“bar”位于`).validation.rejected?.ellipsis).toBe(1)
    expect(check(`Shows "loading..." and "cherry picked from" in \`dev\``, `显示“加载中……”和“拣选自”……`).validation.rejected?.ellipsis).toBe(1)
    expect(check(`The "cherry picked from" note on \`dev\``, `“从……拣选”注释位于……`).validation.rejected?.ellipsis).toBe(1)

    // Repair still strips an edge inline-code ellipsis while preserving a valid quoted ellipsis
    const repaired = check(`The "cherry picked from" note on \`dev\``, `“从……拣选”注释位于……`, new Set([0]))
    expect(repaired.validation.rejected).toBeUndefined()
    expect(repaired.values.get(0)).toBe(`“从……拣选”注释位于`)
  })

  test("escalates host-bridge ellipsis repair guidance with Chinese examples and forbidden characters", async () => {
    const protectedText = protectText("Items fail and drop out of `queue`")
    const { engine, calls } = createMockEngine((_call, index) => {
      if (index === 0) return { stdout: JSON.stringify({ ok: true, text: JSON.stringify([{ id: 0, text: "条目失败并从……中退出" }]) }) }
      if (index === 1) return { stdout: JSON.stringify({ ok: true, text: JSON.stringify([{ id: 0, text: "条目失败并从……中退出" }]) }) }
      if (index === 2) return { stdout: JSON.stringify({ ok: true, text: "条目失败并从……中退出" }) }
      return { stdout: JSON.stringify({ ok: true, text: "条目失败并不再计入" }) }
    })

    const result = await translateProtectedText(
      engine,
      hostBridgeOptions(),
      {},
      "Translate to Simplified Chinese.",
      protectedText,
      1024,
      new AbortController().signal,
      { source: "en", target: "cn" },
    )

    expect(result).toEqual({ text: "条目失败并不再计入 `queue`" })
    expect(calls.length).toBe(4)
    expect(calls[1]!.payload?.systemPrompt).toContain("Do NOT output any ellipsis characters")
    expect(calls[1]!.payload?.systemPrompt).toContain("并不再计入")
    expect(calls[2]!.payload?.systemPrompt).toContain("plain text on one line")
    expect(calls[3]!.payload?.systemPrompt).toContain("previous attempt was still rejected")
    expect(calls[3]!.payload?.systemPrompt).not.toBe(calls[2]!.payload?.systemPrompt)
  })
})
