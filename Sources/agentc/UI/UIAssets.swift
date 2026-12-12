#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

enum UIAssets {
  static func indexHTML(token: String) -> String {
    let encodedToken = jsonStringLiteral(token)
    return htmlTemplate.replacingOccurrences(of: "__AGENTC_TOKEN__", with: encodedToken)
  }

  private static func jsonStringLiteral(_ value: String) -> String {
    if let data = try? JSONEncoder().encode(value),
      let json = String(data: data, encoding: .utf8)
    {
      return json
        .replacingOccurrences(of: "<", with: "\\u003c")
        .replacingOccurrences(of: ">", with: "\\u003e")
        .replacingOccurrences(of: "&", with: "\\u0026")
    }
    return "\"\""
  }

  private static let htmlTemplate = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>agentc</title>
<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'%3E%3Crect width='24' height='24' rx='6' fill='%231c1c21'/%3E%3Ctext x='12' y='16' text-anchor='middle' font-family='ui-monospace,monospace' font-size='11' font-weight='700' fill='%23ffffff'%3Eac%3C/text%3E%3C/svg%3E">
<style>
  :root {
    --r-card: 10px;
    --r-ctl: 6px;
    --r-tag: 999px;

    --bg: #f4f4f6;
    --card: #ffffff;
    --card-2: #f9f9fb;
    --recess-bg: rgba(20, 20, 26, 0.035);
    --seg-bg: rgba(20, 20, 26, 0.055);
    --seg-thumb: #ffffff;
    --seg-edge: 0 1px 2px rgba(20, 20, 26, 0.12), 0 0 0 0.5px rgba(20, 20, 26, 0.08);

    --ctl-bg: #f3f3f6;
    --ctl-bg-hover: #eaeaf0;
    --ctl-border: rgba(20, 20, 26, 0.10);
    --ctl-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.65), 0 1px 1.5px rgba(20, 20, 26, 0.04);

    --btn-sec-bg: #ffffff;
    --btn-sec-hover: #f6f6f9;
    --btn-sec-border: rgba(20, 20, 26, 0.13);
    --btn-sec-shadow: 0 1px 2px rgba(20, 20, 26, 0.05);
    --btn-pri-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.16), 0 1px 2px rgba(20, 20, 26, 0.14);

    --line: #e2e2e8;
    --line-2: #ececf1;
    --fg: #1c1c21;
    --fg-2: #4b4b53;
    --ctl-fg: #5f5f68;
    --muted: #82828b;
    --faint: #b6b6c0;
    --accent: #4f46e5;
    --accent-soft: #eeedfd;
    --accent-fg: #ffffff;
    --ws-icon-border: rgba(79, 70, 229, 0.14);
    --sel: #ecebfb;
    --green: #189a58;
    --green-soft: #e4f6ec;
    --red: #d64545;
    --red-soft: #fbe9e9;
    --amber: #b45309;
    --amber-soft: #fbf0df;
    --pop-bg: rgba(255, 255, 255, 0.95);
    --stage-shadow: 0 4px 16px rgba(15, 18, 28, 0.05), 0 1px 2px rgba(15, 18, 28, 0.03);
    --shadow: 0 16px 40px rgba(20, 22, 30, 0.16), 0 2px 8px rgba(20, 22, 30, 0.06), 0 0 0 1px rgba(20, 22, 30, 0.09);
    --font: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Segoe UI", system-ui, sans-serif;
    --code: ui-monospace, "SF Mono", Menlo, Consolas, monospace;
  }

  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #19191d;
      --card: #232328;
      --card-2: #1f1f24;
      --recess-bg: rgba(255, 255, 255, 0.035);
      --seg-bg: rgba(255, 255, 255, 0.06);
      --seg-thumb: #34343c;
      --seg-edge: inset 0 0.5px 0 rgba(255, 255, 255, 0.10), 0 1px 2px rgba(0, 0, 0, 0.32);

      --ctl-bg: #2c2c32;
      --ctl-bg-hover: #35353d;
      --ctl-border: rgba(255, 255, 255, 0.09);
      --ctl-shadow: inset 0 0.5px 0 rgba(255, 255, 255, 0.08), 0 1px 1.5px rgba(0, 0, 0, 0.22);

      --btn-sec-bg: #2a2a30;
      --btn-sec-hover: #33333a;
      --btn-sec-border: rgba(255, 255, 255, 0.12);
      --btn-sec-shadow: inset 0 0.5px 0 rgba(255, 255, 255, 0.06), 0 1px 2px rgba(0, 0, 0, 0.28);
      --btn-pri-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.25), 0 1px 2px rgba(0, 0, 0, 0.35);

      --line: #33333a;
      --line-2: #2b2b31;
      --fg: #ededf1;
      --fg-2: #b9b9c2;
      --ctl-fg: #a4a4ae;
      --muted: #9898a3;
      --faint: #7c7c86;
      --accent: #a5b4fc;
      --accent-soft: #2a2b46;
      --accent-fg: #14142a;
      --ws-icon-border: rgba(165, 180, 252, 0.16);
      --sel: #33345a;
      --green: #6fd99b;
      --green-soft: #1e3a2b;
      --red: #f28b82;
      --red-soft: #45272a;
      --amber: #f2b544;
      --amber-soft: #3f3220;
      --pop-bg: rgba(37, 37, 43, 0.96);
      --stage-shadow: inset 0 0.5px 0 rgba(255, 255, 255, 0.05), 0 6px 20px rgba(0, 0, 0, 0.24), 0 1px 2px rgba(0, 0, 0, 0.18);
      --shadow: 0 16px 40px rgba(0, 0, 0, 0.55), 0 2px 8px rgba(0, 0, 0, 0.30), 0 0 0 1px rgba(255, 255, 255, 0.10);
    }
  }

  @keyframes flash {
    0%, 35% {
      box-shadow: inset 0 0 0 1px var(--green);
      background: var(--green-soft);
    }
    100% {
      box-shadow: inset 0 0 0 0 transparent;
    }
  }

  @keyframes popIn {
    from {
      opacity: 0;
      transform: scale(0.97);
    }
    to {
      opacity: 1;
      transform: scale(1);
    }
  }

  *, *::before, *::after {
    box-sizing: border-box;
  }

  [hidden] {
    display: none !important;
  }

  html, body {
    margin: 0;
    padding: 0;
    height: 100%;
    background: var(--bg);
    color: var(--fg);
    font-family: var(--font);
    font-size: 13px;
    line-height: 1.4;
    -webkit-font-smoothing: antialiased;
    -moz-osx-font-smoothing: grayscale;
  }

  :lang(zh) body {
    line-height: 1.45;
  }

  body {
    display: flex;
    flex-direction: column;
    overflow: hidden;
  }

  .sr-only {
    position: absolute;
    width: 1px;
    height: 1px;
    padding: 0;
    margin: -1px;
    overflow: hidden;
    clip: rect(0, 0, 0, 0);
    white-space: nowrap;
    border: 0;
  }

  :focus-visible {
    outline: 2px solid var(--accent);
    outline-offset: 1px;
  }

  button, input {
    font-family: inherit;
  }

  .topbar {
    height: 40px;
    flex-shrink: 0;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
    padding: 0 16px;
    user-select: none;
  }

  .topbar-left {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
  }

  body.native-window .topbar-left {
    padding-left: 64px;
  }

  .topbar-right {
    display: flex;
    align-items: center;
    gap: 2px;
    flex-shrink: 0;
  }

  .brand {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 28px;
    font-size: 13px;
    font-weight: 600;
    color: var(--fg);
    letter-spacing: -0.01em;
    flex-shrink: 0;
  }

  .brand-mark {
    width: 18px;
    height: 18px;
    border-radius: 5px;
    background: var(--fg);
    color: var(--card);
    font-family: var(--code);
    font-size: 9.5px;
    font-weight: 700;
    display: grid;
    place-items: center;
    letter-spacing: -0.03em;
  }

  .icon-btn {
    position: relative;
    appearance: none;
    border: 1px solid transparent;
    background: transparent;
    color: var(--fg-2);
    width: 28px;
    height: 28px;
    padding: 0;
    border-radius: var(--r-ctl);
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .icon-btn:hover:not(:disabled) {
    background: var(--ctl-bg);
    border-color: var(--ctl-border);
    color: var(--fg);
  }

  .icon-btn.active {
    background: var(--accent-soft);
    border-color: var(--ws-icon-border);
    color: var(--accent);
    box-shadow: none;
  }

  .icon-btn.active:hover:not(:disabled) {
    background: var(--accent-soft);
    border-color: var(--ws-icon-border);
    color: var(--accent);
    opacity: 0.9;
  }

  .icon-btn-dot {
    position: absolute;
    top: 4px;
    right: 4px;
    width: 6px;
    height: 6px;
    border-radius: 999px;
    background: var(--green);
    box-shadow: 0 0 0 1.5px var(--bg);
  }

  .ws-live-chip {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    height: 17px;
    padding: 0 6px;
    border-radius: var(--r-tag);
    background: var(--green-soft);
    color: var(--green);
    font-size: 10.5px;
    font-weight: 600;
    white-space: nowrap;
    flex-shrink: 0;
  }

  .mon-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    margin-bottom: 8px;
    flex-wrap: wrap;
  }

  .mon-bar-right {
    display: flex;
    align-items: center;
    gap: 6px;
  }

  .mon-item + .mon-item {
    border-top: 1px solid var(--line-2);
  }

  .mon-row.is-clickable {
    cursor: pointer;
    transition: background .12s ease;
  }

  .mon-row.is-clickable:hover {
    background: var(--row-hover, rgba(0, 0, 0, .025));
  }

  .mon-detail {
    background: var(--recess-bg);
    border-top: 1px dashed var(--line-2);
    padding: 8px 12px 10px;
    font-family: var(--code);
    font-size: 11px;
    line-height: 1.55;
    color: var(--fg);
  }

  .mon-detail-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    margin-bottom: 6px;
    color: var(--muted);
    font-size: 10.5px;
  }

  .mon-detail-grid {
    display: grid;
    grid-template-columns: 78px minmax(0, 1fr);
    gap: 3px 10px;
  }

  .mon-detail-k {
    color: var(--muted);
    user-select: none;
  }

  .mon-detail-v {
    color: var(--fg);
    word-break: break-all;
    white-space: pre-wrap;
  }

  .mon-filter-bar {
    display: flex;
    align-items: center;
    gap: 4px;
    flex-wrap: wrap;
    margin-bottom: 8px;
  }

  .mon-pill {
    height: 24px;
    padding: 0 9px;
    border-radius: 6px;
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--muted);
    font-size: 11.5px;
    cursor: pointer;
  }

  .mon-pill.active {
    background: var(--fg);
    color: var(--card);
    border-color: var(--fg);
  }

  .mon-kpis {
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: 6px;
    margin-bottom: 10px;
  }

  .mon-kpi {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: 8px;
    padding: 8px 10px;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }

  .mon-kpi-lbl {
    font-size: 11px;
    color: var(--muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .mon-kpi-val {
    font-size: 14.5px;
    font-weight: 600;
    color: var(--fg);
    font-variant-numeric: tabular-nums;
    letter-spacing: -0.01em;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .mon-kpi-val.is-err {
    color: var(--red);
  }

  .mon-kpi-val.is-ok {
    color: var(--green);
  }

  .mon-kpi-sub {
    font-family: var(--code);
    font-size: 10.5px;
    color: var(--muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .mon-sec-title {
    font-size: 11.5px;
    font-weight: 600;
    color: var(--muted);
    margin: 10px 2px 5px;
    display: flex;
    align-items: center;
    justify-content: space-between;
  }

  .mon-sec-title:first-child {
    margin-top: 2px;
  }

  .mon-row {
    min-height: 38px;
    padding: 7px 12px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  .mon-row + .mon-row {
    border-top: 1px solid var(--line-2);
  }

  .mon-row-main {
    min-width: 0;
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 1px;
  }

  .mon-row-top {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
  }

  .mon-row-title {
    font-size: 12.5px;
    font-weight: 500;
    color: var(--fg);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    min-width: 0;
  }

  .mon-row-title.is-mono {
    font-family: var(--code);
    font-size: 11.5px;
  }

  .mon-row-sub {
    font-size: 11px;
    color: var(--muted);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .mon-row-right {
    display: flex;
    align-items: center;
    gap: 6px;
    flex-shrink: 0;
  }

  .mon-badge {
    display: inline-flex;
    align-items: center;
    height: 17px;
    padding: 0 6px;
    border-radius: 4px;
    background: var(--recess-bg);
    border: 1px solid var(--line-2);
    font-family: var(--code);
    font-size: 10.5px;
    font-weight: 500;
    color: var(--fg-2);
    white-space: nowrap;
  }

  .mon-badge.is-green {
    background: var(--green-soft);
    border-color: transparent;
    color: var(--green);
  }

  .mon-badge.is-red {
    background: var(--red-soft);
    border-color: transparent;
    color: var(--red);
  }

  .mon-badge.is-accent {
    background: var(--accent-soft);
    border-color: transparent;
    color: var(--accent);
  }

  .mon-time {
    font-family: var(--code);
    font-size: 10.5px;
    color: var(--muted);
    white-space: nowrap;
  }

  .lang-btn {
    font-size: 11.5px;
    font-weight: 600;
    letter-spacing: -0.01em;
  }

  .top-divider {
    width: 1px;
    height: 14px;
    background: var(--line);
    margin: 0 5px;
    flex-shrink: 0;
  }

  .runtime-badge {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    height: 22px;
    padding: 0 8px;
    border-radius: var(--r-tag);
    background: var(--recess-bg);
    border: 1px solid var(--line-2);
    font-size: 11px;
    font-weight: 500;
    color: var(--fg-2);
    white-space: nowrap;
  }

  .dot {
    width: 6px;
    height: 6px;
    border-radius: var(--r-tag);
    background: var(--faint);
    flex-shrink: 0;
  }

  .dot.green { background: var(--green); }
  .dot.amber { background: var(--amber); }
  .dot.red { background: var(--red); }

  .field {
    appearance: none;
    border: 1px solid var(--ctl-border);
    background: var(--ctl-bg);
    box-shadow: var(--ctl-shadow);
    color: var(--fg);
    height: 26px;
    padding: 0 10px;
    border-radius: var(--r-ctl);
    font-size: 12.5px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 5px;
    white-space: nowrap;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .field.has-chev {
    padding: 0 7px 0 10px;
  }

  .field:hover:not(:disabled) {
    background: var(--ctl-bg-hover);
  }

  .field:disabled {
    opacity: 0.55;
    cursor: not-allowed;
  }

  .field svg,
  .btn-sec svg {
    flex-shrink: 0;
  }

  .btn-sec {
    appearance: none;
    border: 1px solid var(--btn-sec-border);
    background: var(--btn-sec-bg);
    box-shadow: var(--btn-sec-shadow);
    color: var(--fg);
    height: 26px;
    padding: 0 10px;
    border-radius: var(--r-ctl);
    font-size: 12.5px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 5px;
    white-space: nowrap;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .btn-sec.has-chev {
    padding: 0 7px 0 10px;
  }

  .btn-sec-icon {
    width: 26px;
    padding: 0;
    color: var(--fg-2);
  }

  .btn-sec-xs {
    height: 24px;
    font-size: 12px;
  }

  .btn-sec:hover:not(:disabled) {
    background: var(--btn-sec-hover);
    color: var(--fg);
  }

  .btn-sec:disabled {
    opacity: 0.55;
    cursor: not-allowed;
  }

  .btn-ghost {
    appearance: none;
    border: 1px solid transparent;
    background: transparent;
    color: var(--muted);
    height: 26px;
    padding: 0 9px;
    border-radius: var(--r-ctl);
    font-size: 12px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    white-space: nowrap;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .btn-ghost:hover:not(:disabled) {
    background: var(--ctl-bg);
    border-color: var(--ctl-border);
    color: var(--fg);
  }

  .btn-launch {
    appearance: none;
    border: 1px solid var(--ctl-border);
    background: var(--ctl-bg);
    color: var(--fg-2);
    height: 25px;
    padding: 0 11px;
    border-radius: var(--r-ctl);
    font-size: 12px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    white-space: nowrap;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, opacity 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .btn-launch:hover:not(:disabled) {
    background: var(--card);
    border-color: var(--btn-sec-border);
    color: var(--fg);
  }

  .btn-launch.primary {
    height: 28px;
    padding: 0 14px;
    font-size: 12.5px;
    font-weight: 600;
    background: var(--fg);
    border-color: var(--fg);
    color: var(--card);
    box-shadow: var(--btn-pri-shadow);
  }

  .btn-launch.primary:hover:not(:disabled) {
    background: var(--fg);
    border-color: var(--fg);
    color: var(--card);
    opacity: 0.88;
  }

  .btn-launch:disabled {
    opacity: 0.55;
    cursor: not-allowed;
  }

  .field:active:not(:disabled),
  .btn-sec:active:not(:disabled),
  .btn-launch:active:not(:disabled),
  .btn-ghost:active:not(:disabled),
  .sub-pill:active:not(:disabled),
  .sub-cell:active:not(:disabled),
  .icon-btn:active:not(:disabled),
  .seg-btn:active:not(:disabled) {
    transform: scale(0.97);
  }

  .chev {
    color: var(--muted);
  }

  .canvas-wrap {
    flex: 1;
    overflow-y: auto;
    overflow-x: hidden;
    padding: 0 16px;
  }

  .canvas-wrap.is-settings {
    padding: 0;
    overflow: hidden;
    display: flex;
    flex-direction: column;
  }

  .canvas {
    max-width: 640px;
    width: 100%;
    margin: 0 auto;
    padding: 4px 0 12px;
  }

  .canvas-wrap.is-settings .canvas {
    max-width: none;
    flex: 1;
    min-height: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
  }

  #view-settings,
  #view-monitor {
    flex: 1;
    min-height: 0;
    display: flex;
    border-top: 1px solid var(--line);
  }

  #view-settings[hidden],
  #view-monitor[hidden] {
    display: none;
  }

  .mon-side-win {
    width: 100%;
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
  }

  .mon-side-win .seg-btn {
    padding: 0 4px;
    font-size: 11px;
    text-align: center;
  }

  .mon-side-foot {
    margin-top: auto;
    padding-top: 10px;
    border-top: 1px solid var(--line);
    display: flex;
    flex-direction: column;
    gap: 5px;
  }

  .mon-side-act {
    width: 100%;
    justify-content: center;
  }

  .set-nav-count {
    margin-left: auto;
    font-family: var(--code);
    font-size: 10.5px;
    padding: 0 5px;
    height: 17px;
    line-height: 17px;
    border-radius: 99px;
    background: var(--recess-bg);
    color: var(--muted);
  }

  .set-nav-count.is-red {
    background: var(--red-soft);
    color: var(--red);
  }

  .set-sidebar {
    width: 186px;
    flex-shrink: 0;
    background: var(--card-2);
    border-right: 1px solid var(--line);
    padding: 10px 10px 14px;
    display: flex;
    flex-direction: column;
    gap: 12px;
    overflow-y: auto;
  }

  .set-side-search {
    position: relative;
  }

  .set-side-search .set-search {
    width: 100%;
  }

  .set-nav-sec {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }

  .set-nav-cap {
    font-size: 10.5px;
    font-weight: 600;
    color: var(--muted);
    letter-spacing: 0.03em;
    padding: 0 8px 4px;
    display: flex;
    align-items: center;
    justify-content: space-between;
  }

  .set-nav-sep {
    height: 1px;
    background: var(--line);
    margin: 2px 4px;
  }

  .set-nav-ws {
    width: 100%;
    height: 29px;
    padding: 0 8px;
    margin-bottom: 4px;
    border-radius: var(--r-ctl);
    border: 1px solid var(--ctl-border);
    background: var(--card);
    color: var(--fg);
    font-size: 12px;
    font-weight: 500;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 6px;
    cursor: pointer;
    box-shadow: var(--btn-sec-shadow);
  }

  .set-nav-ws-left {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
  }

  .set-nav-ws-name {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .set-nav-btn {
    width: 100%;
    height: 30px;
    padding: 0 8px;
    border: 0;
    border-radius: var(--r-ctl);
    background: transparent;
    color: var(--ctl-fg);
    font-size: 12.5px;
    font-weight: 500;
    display: flex;
    align-items: center;
    gap: 8px;
    cursor: pointer;
    text-align: left;
    transition: background-color 110ms ease, color 110ms ease;
  }

  .set-nav-btn:hover {
    background: rgba(128, 128, 128, 0.1);
    color: var(--fg);
  }

  .set-nav-btn.active {
    background: var(--card);
    color: var(--fg);
    box-shadow: var(--seg-edge);
  }

  .set-nav-btn svg {
    flex-shrink: 0;
    opacity: 0.72;
  }

  .set-nav-btn.active svg {
    opacity: 1;
    color: var(--accent);
  }

  .set-nav-dot {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: var(--green);
    margin-left: auto;
    flex-shrink: 0;
  }

  .set-main {
    flex: 1;
    min-width: 0;
    overflow-y: auto;
    padding: 16px 20px 24px;
    background: var(--bg);
  }

  .set-main-inner {
    max-width: 580px;
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 14px;
  }

  .set-page-head {
    display: flex;
    flex-direction: column;
    gap: 3px;
    padding: 0 2px 2px;
  }

  .set-page-title-row {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
  }

  .set-page-title {
    font-size: 15px;
    font-weight: 600;
    color: var(--fg);
    letter-spacing: -0.01em;
  }

  .set-scope-pill {
    display: inline-flex;
    align-items: center;
    height: 19px;
    padding: 0 7px;
    border-radius: 99px;
    font-size: 10.5px;
    font-weight: 500;
    background: var(--recess-bg);
    color: var(--muted);
    border: 1px solid var(--line);
  }

  .set-scope-pill.is-global {
    background: rgba(59, 130, 246, 0.1);
    color: var(--accent);
    border-color: rgba(59, 130, 246, 0.22);
  }

  .set-page-desc {
    font-size: 12px;
    color: var(--muted);
    line-height: 1.4;
  }

  .set-group {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }

  .set-group[hidden] {
    display: none;
  }

  .set-group-cap {
    font-size: 11.5px;
    font-weight: 600;
    color: var(--muted);
    padding: 0 2px;
  }

  .set-expert-card-btn {
    width: 100%;
    appearance: none;
    border: 1px solid var(--line);
    border-radius: var(--r-card);
    background: var(--card);
    padding: 10px 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    color: var(--muted);
    font-size: 12px;
    font-weight: 600;
    cursor: pointer;
    text-align: left;
  }

  .set-expert-card-btn:hover {
    color: var(--fg);
  }

  .set-expert-card-btn .chev {
    transition: transform 150ms ease;
  }

  .set-expert-card-btn[aria-expanded="true"] .chev {
    transform: rotate(180deg);
  }

  @media (max-width: 560px) {
    #view-settings,
    #view-monitor {
      flex-direction: column;
    }
    .set-sidebar {
      width: 100%;
      border-right: 0;
      border-bottom: 1px solid var(--line);
      max-height: 180px;
    }
  }

  .list {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--r-card);
    overflow: hidden;
  }

  .list + .list {
    margin-top: 8px;
  }

  .flash {
    animation: flash 720ms ease-out;
  }

  .primary-stage {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--r-card);
    box-shadow: var(--stage-shadow);
    overflow: hidden;
  }

  .stage-head {
    padding: 10px 14px;
    background: var(--card-2);
    border-bottom: 1px solid var(--line-2);
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  .ws-head-left {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
  }

  .ws-head-title {
    font-size: 12px;
    font-weight: 600;
    color: var(--fg-2);
    letter-spacing: -0.01em;
  }

  .ws-count {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    min-width: 18px;
    height: 17px;
    padding: 0 5px;
    border-radius: var(--r-tag);
    background: var(--recess-bg);
    border: 1px solid var(--line-2);
    font-family: var(--code);
    font-size: 10.5px;
    font-weight: 500;
    color: var(--muted);
  }

  .ws-item + .ws-item {
    border-top: 1px solid var(--line-2);
  }

  .ws-row {
    min-height: 56px;
    padding: 10px 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
    transition: background-color 120ms ease;
  }

  .ws-row:hover {
    background: rgba(20, 20, 26, 0.014);
  }

  @media (prefers-color-scheme: dark) {
    .ws-row:hover {
      background: rgba(255, 255, 255, 0.02);
    }
  }

  .ws-left {
    display: flex;
    align-items: center;
    gap: 10px;
    min-width: 0;
    flex: 1;
    cursor: pointer;
  }

  .ws-icon {
    width: 32px;
    height: 32px;
    border-radius: 7px;
    background: var(--ctl-bg);
    border: 1px solid var(--ctl-border);
    color: var(--fg-2);
    display: grid;
    place-items: center;
    flex-shrink: 0;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease;
  }

  .ws-item.is-expanded .ws-icon {
    background: var(--accent-soft);
    border-color: var(--ws-icon-border);
    color: var(--accent);
  }

  .ws-meta {
    min-width: 0;
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 1px;
  }

  .ws-title-line {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
  }

  .ws-name {
    font-size: 13.5px;
    font-weight: 600;
    color: var(--fg);
    line-height: 1.25;
    letter-spacing: -0.01em;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    min-width: 0;
  }

  .ws-path {
    font-family: var(--code);
    font-size: 11px;
    color: var(--muted);
    line-height: 1.3;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .ws-row-actions {
    display: flex;
    align-items: center;
    gap: 6px;
    flex-shrink: 0;
  }

  .ws-launch-split {
    display: inline-flex;
    align-items: center;
    height: 28px;
    border-radius: 7px;
    background: var(--btn-sec-bg);
    border: 1px solid var(--btn-sec-border);
    color: var(--fg);
    box-shadow: var(--btn-sec-shadow);
    overflow: hidden;
    flex-shrink: 0;
    transition: border-color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .ws-launch-split:hover {
    border-color: rgba(20, 20, 26, 0.22);
  }

  .ws-launch-split:active {
    transform: scale(0.975);
  }

  .ws-launch-go {
    appearance: none;
    height: 100%;
    padding: 0 9px;
    border: 0;
    background: transparent;
    color: inherit;
    font-size: 12px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 5px;
    white-space: nowrap;
    transition: background-color 120ms ease;
  }

  .ws-launch-go:hover:not(:disabled) {
    background: var(--btn-sec-hover);
  }

  .ws-launch-go:disabled {
    opacity: 0.55;
    cursor: not-allowed;
  }

  .ws-split-sep {
    width: 1px;
    height: 14px;
    background: var(--line);
    flex-shrink: 0;
  }

  .ws-agent-pick {
    appearance: none;
    height: 100%;
    width: 23px;
    padding: 0;
    border: 0;
    background: transparent;
    color: var(--muted);
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    transition: background-color 120ms ease, color 120ms ease;
  }

  .ws-agent-pick:hover:not(:disabled) {
    background: var(--btn-sec-hover);
    color: var(--fg);
  }

  .ws-agent-pick .chev {
    color: currentColor;
  }

  .agent-logo {
    width: 14px;
    height: 14px;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
    color: var(--fg);
  }

  .agent-logo.is-claude {
    color: #d97757;
  }

  .agent-logo.is-codex {
    color: var(--fg);
  }

  .agent-logo.is-copilot {
    color: #6e40c9;
  }

  .agent-logo.is-agy {
    color: var(--accent);
  }

  @media (prefers-color-scheme: dark) {
    .ws-launch-split:hover {
      border-color: rgba(255, 255, 255, 0.22);
    }
    .agent-logo.is-claude {
      color: #e89275;
    }
    .agent-logo.is-copilot {
      color: #a78bfa;
    }
  }

  .pop-agent-lead {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    min-width: 0;
  }

  .ws-expand-btn {
    appearance: none;
    width: 28px;
    height: 28px;
    padding: 0;
    border: 1px solid transparent;
    border-radius: 7px;
    background: transparent;
    color: var(--muted);
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .ws-expand-btn:hover {
    background: var(--ctl-bg);
    border-color: var(--ctl-border);
    color: var(--fg);
  }

  .ws-expand-btn:active {
    transform: scale(0.95);
  }

  .ws-item.is-expanded .ws-expand-btn {
    background: var(--accent-soft);
    border-color: var(--ws-icon-border);
    color: var(--accent);
  }

  .ws-drawer-wrap {
    display: grid;
    grid-template-rows: 0fr;
    opacity: 0;
    transition: grid-template-rows 220ms cubic-bezier(0.22, 1, 0.36, 1), opacity 180ms ease;
  }

  .ws-item.is-expanded > .ws-drawer-wrap {
    grid-template-rows: 1fr;
    opacity: 1;
  }

  .ws-drawer-inner {
    overflow: hidden;
    min-height: 0;
  }

  .ws-drawer {
    background: var(--card-2);
    border-top: 1px solid var(--line-2);
    padding: 10px 14px 11px;
  }

  .ws-drawer-foot {
    margin-top: 8px;
    padding-top: 7px;
    border-top: 1px solid var(--line-2);
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
  }

  .ws-drawer-links {
    display: flex;
    align-items: center;
    gap: 2px;
  }

  .ws-drawer-link {
    appearance: none;
    border: 0;
    background: transparent;
    color: var(--muted);
    height: 22px;
    padding: 0 7px;
    border-radius: 5px;
    font-size: 11.5px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 4px;
    transition: background-color 120ms ease, color 120ms ease;
  }

  .ws-drawer-link:hover {
    background: var(--ctl-bg);
    color: var(--fg);
  }

  .ws-drawer-link.danger:hover {
    background: var(--red-soft);
    color: var(--red);
  }

  .set-ws-bar {
    height: 34px;
    padding: 0 14px;
    margin-bottom: 8px;
    border-radius: var(--r-card);
    border: 1px solid var(--line);
    background: var(--card-2);
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  .set-ws-left {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
    flex: 1;
  }

  .set-ws-ico {
    color: var(--accent);
    flex-shrink: 0;
  }

  .set-ws-name {
    font-size: 12.5px;
    font-weight: 600;
    color: var(--fg);
    white-space: nowrap;
    flex-shrink: 0;
  }

  .set-ws-sep {
    font-family: var(--code);
    font-size: 11.5px;
    color: var(--faint);
    flex-shrink: 0;
  }

  .set-ws-path {
    font-family: var(--code);
    font-size: 11.5px;
    color: var(--muted);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    min-width: 0;
  }

  .banner-card {
    margin-bottom: 8px;
  }

  .setup-card {
    margin-bottom: 10px;
    padding: 11px 14px;
    display: flex;
    flex-direction: column;
    gap: 8px;
  }

  .setup-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  .setup-title-wrap {
    display: flex;
    align-items: center;
    gap: 8px;
    min-width: 0;
  }

  .setup-title {
    font-size: 12.5px;
    font-weight: 600;
    color: var(--fg);
  }

  .setup-sub {
    font-size: 11.5px;
    color: var(--muted);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .setup-sub.is-err {
    color: var(--red);
  }

  .setup-steps {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }

  .setup-step {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    height: 22px;
    padding: 0 8px;
    border-radius: var(--r-tag);
    background: var(--recess-bg);
    border: 1px solid var(--line-2);
    font-size: 11px;
    font-weight: 500;
    color: var(--muted);
  }

  .setup-step.is-done {
    background: var(--green-soft);
    border-color: transparent;
    color: var(--green);
  }

  .setup-step.is-active {
    background: var(--accent-soft);
    border-color: var(--ws-icon-border);
    color: var(--accent);
  }

  .banner-row {
    min-height: 40px;
    padding: 0 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  .banner-left {
    display: flex;
    align-items: center;
    gap: 8px;
    min-width: 0;
    font-size: 12.5px;
    font-weight: 500;
    color: var(--fg);
  }

  .warn-card {
    min-height: 38px;
    margin-bottom: 8px;
    padding: 5px 14px;
    border-color: rgba(180, 83, 9, 0.30);
    background: var(--amber-soft);
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  @media (prefers-color-scheme: dark) {
    .warn-card {
      border-color: rgba(242, 181, 68, 0.30);
    }
  }

  .warn-left {
    display: flex;
    align-items: center;
    gap: 8px;
    min-width: 0;
    flex: 1;
    font-size: 12.5px;
    font-weight: 500;
    color: var(--fg);
  }

  .warn-text {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    min-width: 0;
  }

  .warn-act {
    border-radius: var(--r-ctl);
    flex-shrink: 0;
  }

  .agent-row {
    min-height: 42px;
    padding: 0 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  .agent-row.is-default {
    min-height: 48px;
  }

  .agent-row + .agent-row {
    border-top: 1px solid var(--line-2);
  }

  .agent-fold-btn {
    appearance: none;
    border: 0;
    border-top: 1px solid var(--line-2);
    background: transparent;
    color: var(--muted);
    width: 100%;
    height: 30px;
    padding: 0 14px;
    font-size: 12px;
    font-weight: 500;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 5px;
    transition: background-color 120ms ease, color 120ms ease;
  }

  .agent-fold-btn:hover {
    background: var(--card-2);
    color: var(--fg-2);
  }

  .agent-info {
    display: flex;
    align-items: center;
    gap: 10px;
    min-width: 0;
  }

  .agent-icon {
    width: 24px;
    height: 24px;
    border-radius: 6px;
    background: var(--ctl-bg);
    border: 1px solid var(--ctl-border);
    color: var(--fg-2);
    display: grid;
    place-items: center;
    flex-shrink: 0;
  }

  .agent-row.is-default .agent-icon {
    background: var(--accent-soft);
    border-color: var(--ws-icon-border);
    color: var(--accent);
  }

  .agent-name {
    font-size: 13px;
    font-weight: 500;
    color: var(--fg);
    white-space: nowrap;
  }

  .agent-row.is-default .agent-name {
    font-size: 13.5px;
    font-weight: 600;
  }

  .btn-set-default {
    height: 25px;
    padding: 0 8px;
    opacity: 0;
    pointer-events: none;
    transition: opacity 120ms ease, background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .agent-row:hover .btn-set-default,
  .agent-row:focus-within .btn-set-default {
    opacity: 1;
    pointer-events: auto;
  }

  .chip-def {
    display: inline-flex;
    align-items: center;
    height: 18px;
    padding: 0 7px;
    border-radius: var(--r-tag);
    background: var(--accent-soft);
    color: var(--accent);
    font-size: 11px;
    font-weight: 500;
    white-space: nowrap;
  }

  .row-actions {
    display: flex;
    align-items: center;
    gap: 6px;
    flex-shrink: 0;
  }

  .row-title {
    font-size: 13px;
    font-weight: 500;
    color: var(--fg);
    white-space: nowrap;
  }

  .sub-config {
    margin-top: 14px;
  }

  .sub-head {
    height: 24px;
    margin-bottom: 6px;
    padding: 0 2px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
  }

  .sub-cap {
    font-size: 11.5px;
    font-weight: 500;
    color: var(--muted);
    white-space: nowrap;
  }

  .sub-tools {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
  }

  .sub-pill {
    appearance: none;
    border: 1px solid transparent;
    background: var(--recess-bg);
    color: var(--fg-2);
    height: 23px;
    padding: 0 6px 0 8px;
    border-radius: 6px;
    font-size: 11.5px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 4px;
    white-space: nowrap;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .sub-pill-shell {
    padding: 0 7px 0 8px;
  }

  .sub-pill:hover:not(:disabled) {
    background: var(--ctl-bg);
    border-color: var(--ctl-border);
    color: var(--fg);
  }

  .sub-pill:disabled {
    opacity: 0.55;
    cursor: not-allowed;
  }

  .sub-pill-lbl {
    max-width: 150px;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .sub-grid {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 6px;
  }

  .sub-cell {
    appearance: none;
    width: 100%;
    min-width: 0;
    height: 36px;
    padding: 0 10px 0 11px;
    border-radius: 8px;
    background: var(--recess-bg);
    border: 1px solid var(--line-2);
    color: var(--fg-2);
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    text-align: left;
    transition: background-color 120ms ease, border-color 120ms ease, color 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .sub-cell:hover:not(:disabled) {
    background: var(--ctl-bg);
    border-color: var(--ctl-border);
    color: var(--fg);
  }

  .sub-cell:hover:not(:disabled) .sub-val {
    color: var(--fg);
  }

  .sub-key {
    font-size: 11.5px;
    font-weight: 400;
    color: var(--muted);
    flex-shrink: 0;
    white-space: nowrap;
  }

  .sub-val-wrap {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    min-width: 0;
  }

  .sub-val {
    font-size: 12px;
    font-weight: 500;
    color: var(--fg-2);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    min-width: 0;
  }

  .sub-val.is-mono {
    font-family: var(--code);
    font-size: 11.5px;
  }

  .sub-chev {
    color: var(--faint);
    flex-shrink: 0;
  }

  .set-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    margin-bottom: 8px;
    min-height: 28px;
  }

  .seg {
    display: inline-flex;
    align-items: center;
    gap: 2px;
    padding: 2px;
    border-radius: calc(var(--r-ctl) + 2px);
    background: var(--seg-bg);
    border: 1px solid var(--ctl-border);
    flex-wrap: wrap;
  }

  .seg-btn {
    appearance: none;
    border: 0;
    background: transparent;
    color: var(--ctl-fg);
    height: 24px;
    padding: 0 9px;
    border-radius: var(--r-ctl);
    font-size: 12px;
    font-weight: 500;
    cursor: pointer;
    white-space: nowrap;
    transition: background-color 120ms ease, color 120ms ease, box-shadow 120ms ease, transform 120ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .seg-btn:hover {
    color: var(--fg);
  }

  .seg-btn.active {
    background: var(--seg-thumb);
    box-shadow: var(--seg-edge);
    color: var(--fg);
  }

  .search-wrap {
    margin-left: auto;
    position: relative;
    flex-shrink: 0;
  }

  .set-search {
    height: 28px;
    width: 138px;
    padding: 0 8px 0 25px;
    border-radius: var(--r-ctl);
    border: 1px solid var(--ctl-border);
    background: var(--card);
    box-shadow: var(--btn-sec-shadow);
    color: var(--fg);
    font-size: 12px;
    transition: border-color 120ms ease;
  }

  .set-search::placeholder {
    color: var(--muted);
  }

  .set-search:focus {
    outline: none;
    border-color: var(--accent);
  }

  .search-ico {
    position: absolute;
    left: 8px;
    top: 50%;
    transform: translateY(-50%);
    color: var(--muted);
    pointer-events: none;
  }

  .set-row {
    min-height: 50px;
    padding: 9px 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    border-top: 1px solid var(--line-2);
  }

  .set-row.first-visible,
  .set-sec-head.first-visible {
    border-top: 0;
  }

  .row-meta {
    min-width: 0;
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }

  .row-desc {
    font-size: 11px;
    color: var(--muted);
    line-height: 1.38;
  }

  .set-sec-head {
    padding: 7px 14px;
    font-size: 11px;
    font-weight: 600;
    color: var(--muted);
    background: var(--card-2);
    border-top: 1px solid var(--line-2);
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
  }

  .set-expert-btn {
    width: 100%;
    appearance: none;
    border: 0;
    background: var(--card-2);
    padding: 9px 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    color: var(--muted);
    font-size: 11.5px;
    font-weight: 600;
    cursor: pointer;
    border-top: 1px solid var(--line-2);
    text-align: left;
  }

  .set-expert-btn:hover {
    color: var(--fg);
  }

  .set-expert-btn .chev {
    transition: transform 150ms ease;
  }

  .set-expert-btn[aria-expanded="true"] .chev {
    transform: rotate(180deg);
  }

  .sec-sub {
    font-size: 11px;
    color: var(--muted);
    margin: -3px 2px 6px;
  }

  .set-ws-actions {
    display: flex;
    align-items: center;
    gap: 6px;
    flex-shrink: 0;
  }

  .set-input {
    height: 27px;
    width: 224px;
    max-width: 56%;
    padding: 0 9px;
    border-radius: var(--r-ctl);
    border: 1px solid var(--ctl-border);
    background: var(--card-2);
    color: var(--fg);
    font-family: var(--code);
    font-size: 12px;
    transition: border-color 120ms ease, background-color 120ms ease;
  }

  .set-input::placeholder {
    color: var(--faint);
  }

  .set-input:focus {
    outline: none;
    border-color: var(--accent);
    background: var(--card);
  }

  .set-input.is-invalid {
    border-color: var(--red);
    background: var(--red-soft);
  }

  .set-input-sm {
    width: 112px;
  }

  .env-list-wrap {
    border-top: 1px solid var(--line-2);
  }

  .env-row {
    height: 42px;
    padding: 0 14px;
    display: flex;
    align-items: center;
    gap: 6px;
  }

  .env-row + .env-row {
    border-top: 1px solid var(--line-2);
  }

  .env-row .set-input {
    max-width: none;
  }

  .env-row .env-key {
    width: 148px;
    flex: 0 1 148px;
  }

  .env-row .env-val {
    flex: 1;
    width: auto;
    min-width: 0;
  }

  .env-eq {
    font-family: var(--code);
    font-size: 12px;
    color: var(--faint);
    flex-shrink: 0;
  }

  .env-del:hover:not(:disabled) {
    background: var(--red-soft);
    border-color: rgba(214, 69, 69, 0.2);
    color: var(--red);
  }

  .lib-switch {
    position: relative;
    display: inline-flex;
    align-items: center;
    width: 28px;
    height: 16px;
    cursor: pointer;
    flex-shrink: 0;
  }

  .lib-switch input {
    position: absolute;
    opacity: 0;
    width: 0;
    height: 0;
    margin: 0;
  }

  .lib-switch-track {
    width: 28px;
    height: 16px;
    border-radius: var(--r-tag);
    background: var(--line);
    position: relative;
    transition: background-color 140ms ease;
  }

  .lib-switch-track::after {
    content: "";
    position: absolute;
    top: 2px;
    left: 2px;
    width: 12px;
    height: 12px;
    border-radius: var(--r-tag);
    background: #ffffff;
    box-shadow: 0 1px 2px rgba(0, 0, 0, 0.22);
    transition: transform 140ms ease, background-color 140ms ease;
  }

  .lib-switch input:checked + .lib-switch-track {
    background: var(--accent);
  }

  .lib-switch input:checked + .lib-switch-track::after {
    transform: translateX(12px);
    background: var(--accent-fg);
  }

  .lib-switch input:focus-visible + .lib-switch-track {
    outline: 2px solid var(--accent);
    outline-offset: 2px;
  }

  .sec-cap {
    font-size: 11.5px;
    font-weight: 500;
    color: var(--muted);
    padding: 0 2px;
    margin: 10px 0 5px;
  }

  .sec-cap:first-child {
    margin-top: 2px;
  }

  .data-row {
    min-height: 44px;
    padding: 6px 14px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }

  .data-row + .data-row {
    border-top: 1px solid var(--line-2);
  }

  .data-main {
    display: flex;
    align-items: center;
    gap: 7px;
    min-width: 0;
    flex-wrap: wrap;
  }

  .data-name {
    font-size: 13px;
    font-weight: 500;
    color: var(--fg);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .mono-tag {
    display: inline-flex;
    align-items: center;
    height: 19px;
    padding: 0 7px;
    border-radius: var(--r-tag);
    background: var(--ctl-bg);
    border: 1px solid var(--ctl-border);
    color: var(--ctl-fg);
    font-family: var(--code);
    font-size: 11px;
    white-space: nowrap;
  }

  .danger-act {
    color: var(--muted);
  }

  .danger-act:hover:not(:disabled) {
    background: var(--red-soft);
    border-color: rgba(214, 69, 69, 0.22);
    color: var(--red);
  }

  .danger-confirm {
    background: var(--red-soft);
    border-color: rgba(214, 69, 69, 0.28);
    color: var(--red);
    font-weight: 600;
  }

  .danger-confirm:hover:not(:disabled) {
    background: var(--red);
    border-color: var(--red);
    color: #ffffff;
  }

  .empty-row {
    height: 44px;
    padding: 0 14px;
    display: flex;
    align-items: center;
    color: var(--muted);
    font-size: 12.5px;
  }

  .json-box {
    border-radius: var(--r-card);
  }

  .json-head {
    height: 38px;
    padding: 0 14px;
    border-bottom: 1px solid var(--line-2);
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
  }

  .json-path {
    font-family: var(--code);
    font-size: 11.5px;
    color: var(--muted);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .json-pre {
    margin: 0;
    padding: 12px 14px;
    font-family: var(--code);
    font-size: 11.5px;
    line-height: 1.55;
    color: var(--fg-2);
    overflow: auto;
    max-height: 320px;
  }

  .set-hint-line {
    margin-top: 8px;
    padding: 0 4px;
    font-size: 11.5px;
    color: var(--muted);
    line-height: 1.4;
  }

  .status-pill {
    position: fixed;
    left: 50%;
    bottom: 14px;
    transform: translateX(-50%);
    z-index: 450;
    max-width: calc(100% - 32px);
    padding: 5px 12px;
    border-radius: var(--r-tag);
    background: var(--pop-bg);
    backdrop-filter: blur(20px);
    -webkit-backdrop-filter: blur(20px);
    box-shadow: var(--shadow);
    color: var(--fg);
    font-size: 11.5px;
    font-weight: 500;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
    pointer-events: none;
  }

  .status-pill.err {
    color: var(--red);
  }

  .pop {
    position: fixed;
    z-index: 500;
    min-width: 204px;
    max-width: 316px;
    background: var(--pop-bg);
    backdrop-filter: blur(24px);
    -webkit-backdrop-filter: blur(24px);
    border-radius: var(--r-card);
    box-shadow: var(--shadow);
    padding: 4px;
    transform-origin: var(--pop-origin, top right);
    animation: popIn 130ms cubic-bezier(0.23, 1, 0.32, 1);
  }

  .pop.pop-wide {
    min-width: 280px;
    max-width: 344px;
  }

  .pop-cap {
    font-size: 11px;
    font-weight: 500;
    color: var(--muted);
    padding: 4px 8px 3px;
  }

  .pop-list {
    display: flex;
    flex-direction: column;
    gap: 1px;
    max-height: 230px;
    overflow-y: auto;
  }

  .pop-item {
    appearance: none;
    border: 0;
    background: transparent;
    color: var(--fg);
    width: 100%;
    min-height: 28px;
    padding: 5px 8px;
    border-radius: var(--r-ctl);
    font-size: 12.5px;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    text-align: left;
    transition: background-color 100ms ease;
  }

  .pop-item:hover {
    background: var(--ctl-bg);
  }

  .pop-item.sel {
    background: var(--sel);
    color: var(--fg);
    font-weight: 500;
  }

  .pop-item-main {
    min-width: 0;
    flex: 1;
  }

  .pop-title-row {
    display: flex;
    align-items: center;
    gap: 6px;
    min-width: 0;
  }

  .pop-item-title {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .pop-badge {
    display: inline-flex;
    align-items: center;
    height: 16px;
    padding: 0 6px;
    border-radius: var(--r-tag);
    background: var(--accent-soft);
    color: var(--accent);
    font-size: 10px;
    font-weight: 600;
    line-height: 1;
    white-space: nowrap;
    flex-shrink: 0;
  }

  .pop-item.sel .pop-badge {
    background: var(--card);
  }

  .pop-item-desc {
    font-size: 11px;
    font-weight: 400;
    color: var(--muted);
    line-height: 1.35;
    margin-top: 2px;
    white-space: normal;
  }

  .pop-item-sub {
    font-family: var(--code);
    font-size: 10.5px;
    color: var(--muted);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .pop-check {
    width: 14px;
    height: 14px;
    color: var(--accent);
    flex-shrink: 0;
  }

  .pop-sep {
    height: 1px;
    background: var(--line-2);
    margin: 4px 2px;
  }

  .pop-form {
    display: flex;
    align-items: center;
    gap: 5px;
    padding: 3px 2px 2px;
  }

  .pop-input {
    flex: 1;
    min-width: 0;
    height: 28px;
    padding: 0 8px;
    border-radius: var(--r-ctl);
    border: 1px solid var(--ctl-border);
    background: var(--card);
    color: var(--fg);
    font-family: var(--code);
    font-size: 11.5px;
    transition: border-color 120ms ease;
  }

  .pop-input:focus {
    outline: none;
    border-color: var(--accent);
  }

  .pop-form button {
    height: 28px;
    padding: 0 11px;
    border-radius: var(--r-ctl);
    flex-shrink: 0;
  }

  .pop-err {
    font-size: 11px;
    color: var(--red);
    padding: 3px 6px 2px;
  }

  @media (prefers-reduced-motion: reduce) {
    *, *::before, *::after {
      animation-duration: 0.01ms !important;
      transition-duration: 0.01ms !important;
    }
  }
</style>
</head>
<body>
<header class="topbar" id="topbar">
  <div class="topbar-left">
    <button type="button" class="icon-btn" id="btn-back" data-i18n-title="top.backTitle" data-i18n-aria="top.backTitle" hidden>
      <svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10 3.5 5.5 8l4.5 4.5"/></svg>
    </button>
    <span class="brand">
      <span class="brand-mark" aria-hidden="true">ac</span>
      <span>agentc</span>
    </span>
  </div>
  <div class="topbar-right">
    <span class="runtime-badge" id="runtime-badge">
      <span class="dot green" id="runtime-dot"></span>
      <span id="runtime-label">Apple</span>
    </span>
    <span class="top-divider" aria-hidden="true"></span>
    <button type="button" class="icon-btn lang-btn" id="btn-lang" data-i18n-title="top.langTitle" data-i18n-aria="top.langTitle">中</button>
    <button type="button" class="icon-btn" id="btn-refresh" data-i18n-title="top.refreshTitle" data-i18n-aria="top.refreshTitle">
      <svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M13.5 8a5.5 5.5 0 1 1-1.45-3.72"/><path d="M13.5 2.75v2.75h-2.75"/></svg>
    </button>
    <button type="button" class="icon-btn" id="btn-monitor" data-i18n-title="top.monitorTitle" data-i18n-aria="top.monitorTitle" aria-pressed="false">
      <svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M1.8 8.2h2.6l1.7-4.4 2.8 8.4 1.8-4h3.5"/></svg>
      <span class="icon-btn-dot" id="mon-live-dot" hidden></span>
    </button>
    <button type="button" class="icon-btn" id="btn-settings" data-i18n-title="top.settingsTitle" data-i18n-aria="top.settingsTitle" aria-pressed="false">
      <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="3.2"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9c.26.604.852.997 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1Z"/></svg>
    </button>
  </div>
</header>

<main class="canvas-wrap" id="canvas-wrap">
  <div class="canvas">
    <h1 class="sr-only">agentc</h1>

    <section id="view-agents">
      <div class="list setup-card" id="setup-banner" hidden>
        <div class="setup-head">
          <div class="setup-title-wrap">
            <span class="dot amber" id="setup-dot"></span>
            <span class="setup-title" id="setup-title" data-i18n="setup.title">首次使用需初始化运行环境</span>
          </div>
          <button type="button" class="btn-sec" id="btn-setup-prepare" data-i18n="setup.prepareBtn">一键准备</button>
        </div>
        <div class="setup-steps" id="setup-steps"></div>
        <div class="setup-sub" id="setup-sub" hidden></div>
      </div>

      <div class="list warn-card" id="issues-banner" hidden>
        <div class="warn-left">
          <span class="dot amber"></span>
          <span class="warn-text" id="issues-banner-text"></span>
        </div>
        <button type="button" class="btn-sec warn-act" id="btn-fix-issues" data-i18n="home.fixIssues">一键移除</button>
      </div>

      <div class="primary-stage" id="primary-stage">
        <div class="stage-head">
          <div class="ws-head-left">
            <span class="ws-head-title" data-i18n="ws.listTitle">工作区</span>
            <span class="ws-count" id="ws-count">1</span>
          </div>
          <button type="button" class="btn-sec btn-sec-xs" id="btn-add-workspace">
            <span aria-hidden="true">＋</span>
            <span data-i18n="ws.addBtn">添加工作区</span>
          </button>
        </div>
        <div id="workspaces-list"></div>
      </div>
    </section>

    <section id="view-settings" hidden>
      <aside class="set-sidebar" aria-label="Settings navigation">
        <div class="set-side-search">
          <svg width="12" height="12" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" class="search-ico" aria-hidden="true"><circle cx="7.2" cy="7.2" r="4.4"/><path d="m10.5 10.5 2.8 2.8"/></svg>
          <input type="search" name="settings-search" class="set-search" id="set-search" data-i18n-placeholder="set.searchPlaceholder" placeholder="查找设置" spellcheck="false">
        </div>

        <div class="set-nav-sec" id="set-tabs" role="tablist">
          <div class="set-nav-cap" data-i18n="set.globalTitle">本机全局</div>
          <button type="button" class="set-nav-btn active" role="tab" data-tab="proxy">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="8" cy="8" r="6"/><path d="M2.2 8h11.6M8 2a9.2 9.2 0 0 1 0 12M8 2a9.2 9.2 0 0 0 0 12"/></svg>
            <span data-i18n="set.tab.proxy">全局代理</span>
            <span class="set-nav-dot" id="nav-proxy-dot" hidden></span>
          </button>
          <button type="button" class="set-nav-btn" role="tab" data-tab="data">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2.5 5.2 8 2.3l5.5 2.9L8 8.1 2.5 5.2Z"/><path d="M2.5 8.4 8 11.3l5.5-2.9M2.5 11.4 8 14.3l5.5-2.9"/></svg>
            <span data-i18n="set.tab.data">本机资源</span>
          </button>

          <div class="set-nav-sep" aria-hidden="true"></div>

          <div class="set-nav-cap" data-i18n="set.scopeWorkspace">工作区</div>
          <button type="button" class="set-nav-ws" id="btn-set-workspace" data-i18n-aria="top.wsAria" aria-haspopup="dialog" aria-expanded="false">
            <span class="set-nav-ws-left">
              <svg width="13" height="13" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 4.5A1.5 1.5 0 0 1 3.5 3h2.6a1.5 1.5 0 0 1 1.1.48l.82.9A1 1 0 0 0 8.76 4.7H12.5A1.5 1.5 0 0 1 14 6.2v5.3a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.5v-7Z"/></svg>
              <span class="set-nav-ws-name" id="set-ws-name">workspace</span>
            </span>
            <svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>
          </button>
          <span id="set-ws-path" hidden>.agentc/settings.json</span>

          <button type="button" class="set-nav-btn" role="tab" data-tab="mounts">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3.5 2.5h5.8L12.5 5.7V13a1 1 0 0 1-1 1h-8a1 1 0 0 1-1-1V3.5a1 1 0 0 1 1-1Z"/><path d="M9 2.5v3.5h3.5"/></svg>
            <span data-i18n="set.tab.mounts">文件与环境</span>
          </button>
          <button type="button" class="set-nav-btn" role="tab" data-tab="identity">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 2.2 13 4.4v3.4c0 3.1-2.1 5.4-5 6.2-2.9-.8-5-3.1-5-6.2V4.4L8 2.2Z"/></svg>
            <span data-i18n="set.tab.identity">伪装与网络</span>
          </button>
          <button type="button" class="set-nav-btn" role="tab" data-tab="advanced">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2.5 4.5h11M2.5 8h11M2.5 11.5h11"/><circle cx="5.5" cy="4.5" r="1.4" fill="var(--card)"/><circle cx="10.5" cy="8" r="1.4" fill="var(--card)"/><circle cx="6.5" cy="11.5" r="1.4" fill="var(--card)"/></svg>
            <span data-i18n="set.tab.advanced">MCP 与高级</span>
          </button>
          <button type="button" class="set-nav-btn" role="tab" data-tab="json">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5.5 3.5c-1 0-1.5.5-1.5 1.5v1.8c0 .7-.4 1.2-1 1.2.6 0 1 .5 1 1.2V11c0 1 .5 1.5 1.5 1.5M10.5 3.5c1 0 1.5.5 1.5 1.5v1.8c0 .7.4 1.2 1 1.2-.6 0-1 .5-1 1.2V11c0 1-.5 1.5-1.5 1.5"/></svg>
            <span data-i18n="set.tab.json">原始 JSON</span>
          </button>
        </div>
      </aside>

      <div class="set-main">
        <div class="set-main-inner">
          <div class="set-page-head" id="set-page-head">
            <div class="set-page-title-row">
              <span class="set-page-title" id="set-page-title">全局代理</span>
              <span class="set-scope-pill is-global" id="set-page-scope">本机全局</span>
            </div>
            <div class="set-page-desc" id="set-page-desc">所有工作区共享的虚拟机网络出口，无需修改宿主机代理</div>
          </div>

          <div id="set-list" style="display:flex;flex-direction:column;gap:14px">
            <div class="set-group" data-tab="proxy">
              <div class="list">
                <div class="set-row first-visible" id="row-proxy-mode" data-tab="proxy" data-keywords="proxy mode builtin direct 代理 模式 全局 直连">
                  <div class="row-meta">
                    <span class="row-title" data-i18n="set.proxyMode">内置全局代理</span>
                    <div class="row-desc" data-i18n="set.proxyModeDesc">开启后虚拟机所有出站流量自动走内置 Mihomo，与宿主机分流互不干扰</div>
                  </div>
                  <div class="seg" id="seg-proxy-mode" role="group">
                    <button type="button" class="seg-btn" data-pmode="direct" data-i18n="set.proxyMode.direct">关闭</button>
                    <button type="button" class="seg-btn" data-pmode="builtin" data-i18n="set.proxyMode.builtin">开启</button>
                  </div>
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="proxy" data-proxy-group="builtin">
              <div class="set-group-cap" data-i18n="set.sec.proxyRoute">节点与出口链路</div>
              <div class="list">
                <div class="set-row" id="row-builtin-proxy-source" data-tab="proxy" data-proxy-group="builtin" data-keywords="proxy node subscription vless trojan ss hysteria2 yaml 节点 订阅 链接">
                  <div class="row-meta">
                    <label class="row-title" for="f-builtin-proxy-source" data-i18n="set.proxySource">节点 / 订阅 / YAML</label>
                    <div class="row-desc" data-i18n="set.proxySourceDesc">支持 vless/hy2/ss/trojan 链接、机场订阅或本地 Clash YAML 文件</div>
                  </div>
                  <div class="row-actions" style="max-width:56%;flex:1;justify-content:flex-end">
                    <input id="f-builtin-proxy-source" name="builtin-proxy-source" class="set-input" style="max-width:none;flex:1" data-i18n-placeholder="set.proxySourcePlaceholder" placeholder="粘贴链接或选择 YAML" spellcheck="false">
                    <button type="button" class="btn-sec" id="btn-proxy-pick-file" data-i18n="set.proxyPickFile" hidden>选 YAML</button>
                    <button type="button" class="btn-sec" id="btn-proxy-import" data-i18n="set.proxyImport">导入</button>
                  </div>
                </div>

                <div class="set-row" id="row-builtin-proxy-node" data-tab="proxy" data-proxy-group="builtin" data-keywords="proxy exit node 出口 节点">
                  <div class="row-meta">
                    <span class="row-title" data-i18n="set.proxyNode">前置 / 出口节点</span>
                    <div class="row-desc" data-i18n="set.proxyNodeDesc">虚拟机出站与 DNS 解析所使用的海外代理节点</div>
                  </div>
                  <button type="button" class="field has-chev" id="btn-proxy-node" aria-haspopup="dialog" aria-expanded="false" disabled>
                    <span id="lbl-proxy-node" data-i18n="set.proxyNodeEmpty">未导入节点</span>
                    <svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>
                  </button>
                </div>

                <div class="set-row" id="row-builtin-proxy-landing" data-tab="proxy" data-proxy-group="builtin" data-keywords="landing residential socks5 dialer 链式 落地 住宅">
                  <div class="row-meta">
                    <span class="row-title" data-i18n="set.proxyLanding">链式落地（可选）</span>
                    <div class="row-desc" data-i18n="set.proxyLandingDesc">第二跳住宅/ISP 节点，自动通过前置节点中转，对外隐藏机房 IP</div>
                  </div>
                  <button type="button" class="field has-chev" id="btn-proxy-landing" aria-haspopup="dialog" aria-expanded="false">
                    <span id="lbl-proxy-landing" data-i18n="set.proxyLandingNone">不使用</span>
                    <svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>
                  </button>
                </div>

                <div class="set-row" id="row-builtin-proxy-test" data-tab="proxy" data-proxy-group="builtin" data-keywords="test connectivity ping dns latency ip 测试 连通性 测速">
                  <div class="row-meta">
                    <div class="row-title" data-i18n="set.proxyTestTitle">连通性测试</div>
                    <div id="lbl-proxy-test-result" class="row-desc" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis" data-i18n="set.proxyTestIdle">模拟虚拟机真实路径验证 DNS 解析与最终出口 IP</div>
                  </div>
                  <button type="button" class="btn-sec" id="btn-proxy-test" data-i18n="set.proxyTestBtn" disabled>测试</button>
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="mounts">
              <div class="set-group-cap" data-i18n="set.sec.files">目录隔离与挂载</div>
              <div class="list">
                <div class="set-row" id="row-excludes" data-tab="mounts" data-keywords="excludes excluded folders mask 排除 遮蔽 目录">
                  <div class="row-meta">
                    <label class="row-title" for="f-excludes" data-i18n="set.excludes">排除目录</label>
                    <div class="row-desc" data-i18n="set.excludesDesc">用空目录遮蔽敏感文件夹，Agent 无法读取，多个用逗号分隔</div>
                  </div>
                  <input id="f-excludes" name="excludes" class="set-input" data-i18n-placeholder="set.excludesPlaceholder" placeholder=".env, secrets" spellcheck="false">
                </div>

                <div class="set-row" id="row-mounts" data-tab="mounts" data-keywords="additional mounts bind volume 额外 挂载">
                  <div class="row-meta">
                    <label class="row-title" for="f-mounts" data-i18n="set.mounts">额外挂载</label>
                    <div class="row-desc" data-i18n="set.mountsDesc">把宿主机其他目录或文件映射进容器，多个用逗号分隔</div>
                  </div>
                  <input id="f-mounts" name="additional-mounts" class="set-input" data-i18n-placeholder="set.mountsPlaceholder" placeholder="~/.gitconfig, ~/docs" spellcheck="false">
                </div>

                <div class="set-row" id="row-mount-scheme" data-tab="mounts" data-keywords="mount path scheme workspace host 挂载 路径">
                  <div class="row-meta">
                    <span class="row-title" data-i18n="set.mountScheme">挂载路径模式</span>
                    <div class="row-desc" data-i18n="set.mountSchemeDesc">工作区在容器内的目录路径，默认映射为 /workspace（隐藏本机用户名）</div>
                  </div>
                  <button type="button" class="field has-chev" id="btn-mount-scheme" aria-haspopup="dialog" aria-expanded="false">
                    <span id="lbl-mount-scheme">默认 (/workspace)</span>
                    <svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>
                  </button>
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="mounts">
              <div class="set-group-cap" data-i18n="set.sec.env">环境变量</div>
              <div class="list">
                <div class="set-row" id="row-env-head" data-tab="mounts" data-keywords="environment variables env 环境变量">
                  <div class="row-meta">
                    <span class="row-title" data-i18n="set.env">自定义环境变量</span>
                    <div class="row-desc" data-i18n="set.envDesc">仅注入当前工作区容器的键值对，修改后自动保存</div>
                  </div>
                  <button type="button" class="btn-sec" id="btn-add-env" data-i18n="set.addEnv">＋ 添加变量</button>
                </div>

                <div class="env-list-wrap" id="env-rows" data-tab="mounts" data-keywords="environment variables env key value 环境变量">
                  <div class="env-row">
                    <input name="env-key" class="set-input env-key" placeholder="KEY" spellcheck="false">
                    <span class="env-eq">=</span>
                    <input name="env-val" class="set-input env-val" placeholder="VALUE" spellcheck="false">
                    <button type="button" class="icon-btn env-del" aria-label="Remove">
                      <svg width="12" height="12" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" aria-hidden="true"><path d="m3 3 6 6M9 3l-6 6"/></svg>
                    </button>
                  </div>
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="identity">
              <div class="set-group-cap" data-i18n="set.sec.identity">系统环境伪装</div>
              <div class="list">
                <div class="set-row" id="row-hostname" data-tab="identity" data-keywords="hostname guest 主机名">
                  <div class="row-meta">
                    <label class="row-title" for="f-hostname" data-i18n="set.hostname">主机名</label>
                    <div class="row-desc" data-i18n="set.hostnameDesc">容器内显示的电脑名称，留空默认 dev</div>
                  </div>
                  <input id="f-hostname" name="hostname" class="set-input set-input-sm" placeholder="dev" spellcheck="false">
                </div>

                <div class="set-row" id="row-timezone" data-tab="identity" data-keywords="timezone tz 时区">
                  <div class="row-meta">
                    <label class="row-title" for="f-timezone" data-i18n="set.timezone">时区</label>
                    <div class="row-desc" data-i18n="set.timezoneDesc">容器内系统时区，留空在代理模式下默认 America/Los_Angeles</div>
                  </div>
                  <input id="f-timezone" name="timezone" class="set-input" placeholder="America/Los_Angeles" spellcheck="false">
                </div>

                <div class="set-row" id="row-locale" data-tab="identity" data-keywords="locale lang 区域 语言">
                  <div class="row-meta">
                    <label class="row-title" for="f-locale" data-i18n="set.locale">区域语言</label>
                    <div class="row-desc" data-i18n="set.localeDesc">容器内 POSIX 语言，留空在代理模式下默认 en_US.UTF-8</div>
                  </div>
                  <input id="f-locale" name="locale" class="set-input set-input-sm" placeholder="en_US.UTF-8" spellcheck="false">
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="identity">
              <div class="set-group-cap" data-i18n="set.sec.wsProxy">单独 SOCKS5 覆盖（仅关闭全局代理时生效）</div>
              <div class="list">
                <div class="set-row" id="row-socks5-proxy" data-tab="identity" data-keywords="socks5 proxy network 代理 网络">
                  <div class="row-meta">
                    <label class="row-title" for="f-socks5-proxy" data-i18n="set.socks5Proxy">自定义 SOCKS5 地址</label>
                    <div class="row-desc" data-i18n="set.socks5ProxyDesc">仅当「全局代理」关闭时生效，留空则直连</div>
                  </div>
                  <input id="f-socks5-proxy" name="socks5-proxy" class="set-input" placeholder="socks5://127.0.0.1:1080" spellcheck="false">
                </div>

                <div class="set-row" id="row-socks5-dns" data-tab="identity" data-keywords="socks5 dns resolver 域名解析">
                  <div class="row-meta">
                    <label class="row-title" for="f-socks5-dns" data-i18n="set.socks5Dns">SOCKS5 DNS</label>
                    <div class="row-desc" data-i18n="set.socks5DnsDesc">配合自定义 SOCKS5 使用的远端 DNS，留空默认 1.1.1.1:53</div>
                  </div>
                  <input id="f-socks5-dns" name="socks5-dns" class="set-input" placeholder="1.1.1.1:53" spellcheck="false">
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="advanced">
              <div class="set-group-cap" data-i18n="set.sec.mcp">宿主机 MCP 桥接</div>
              <div class="list">
                <div class="set-row" id="row-mcp-upstream" data-tab="advanced" data-keywords="mcp proxy upstream localhost 上游">
                  <div class="row-meta">
                    <label class="row-title" for="f-mcp-upstream" data-i18n="set.mcpUpstream">MCP 代理上游</label>
                    <div class="row-desc" data-i18n="set.mcpUpstreamDesc">把宿主机本地 HTTP MCP 服务安全转发进容器（不需要可留空）</div>
                  </div>
                  <input id="f-mcp-upstream" name="mcp-upstream" class="set-input" placeholder="http://127.0.0.1:3425" spellcheck="false">
                </div>

                <div class="set-row" id="row-mcp-port" data-tab="advanced" data-keywords="mcp proxy port 端口">
                  <div class="row-meta">
                    <label class="row-title" for="f-mcp-port" data-i18n="set.mcpPort">容器内 MCP 端口</label>
                    <div class="row-desc" data-i18n="set.mcpPortDesc">容器里访问 mcp.internal 时使用的端口，默认 3426</div>
                  </div>
                  <input id="f-mcp-port" name="mcp-port" class="set-input set-input-sm" type="number" min="1" max="65535" placeholder="3426">
                </div>

                <div class="set-row" id="row-mcp-alias" data-tab="advanced" data-keywords="mcp proxy alias hostname 别名">
                  <div class="row-meta">
                    <label class="row-title" for="f-mcp-alias" data-i18n="set.mcpAlias">MCP 脱敏主机名</label>
                    <div class="row-desc" data-i18n="set.mcpAliasDesc">在 MCP 返回内容里替换本机真实电脑名，防止泄露宿主机身份</div>
                  </div>
                  <input id="f-mcp-alias" name="mcp-alias" class="set-input set-input-sm" placeholder="dev-host" spellcheck="false">
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="advanced">
              <div class="set-group-cap" data-i18n="set.sec.args">Agent 启动参数</div>
              <div class="list">
                <div class="set-row" id="row-default-args" data-tab="advanced" data-keywords="default arguments cli 默认 参数">
                  <div class="row-meta">
                    <label class="row-title" for="f-default-args" data-i18n="set.defaultArgs">默认参数</label>
                    <div class="row-desc" data-i18n="set.defaultArgsDesc">启动时未额外传参才使用的默认参数，逗号分隔</div>
                  </div>
                  <input id="f-default-args" name="default-args" class="set-input" placeholder="--model, opus" spellcheck="false">
                </div>

                <div class="set-row" id="row-additional-args" data-tab="advanced" data-keywords="additional arguments extra cli 附加 参数">
                  <div class="row-meta">
                    <label class="row-title" for="f-additional-args" data-i18n="set.additionalArgs">附加参数</label>
                    <div class="row-desc" data-i18n="set.additionalArgsDesc">每次启动都会固定追加的命令行参数，逗号分隔</div>
                  </div>
                  <input id="f-additional-args" name="additional-args" class="set-input" placeholder="--verbose" spellcheck="false">
                </div>
              </div>
            </div>

            <div class="set-group" data-tab="advanced" id="group-expert-toggle">
              <button type="button" class="set-expert-card-btn" id="btn-toggle-expert" aria-expanded="false">
                <span data-i18n="set.sec.expert">专家选项（一般无需修改）</span>
                <svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>
              </button>
            </div>

            <div class="set-group" data-tab="advanced" data-expert-group="1">
              <div class="list">
                <div class="set-row" id="row-bootstrap" data-tab="advanced" data-expert="1" data-keywords="bootstrap init script 启动 脚本">
                  <div class="row-meta">
                    <label class="row-title" for="f-bootstrap" data-i18n="set.bootstrap">启动初始化脚本</label>
                    <div class="row-desc" data-i18n="set.bootstrapDesc">容器就绪后、主 Agent 运行前执行的自定义脚本路径</div>
                  </div>
                  <input id="f-bootstrap" name="bootstrap" class="set-input" placeholder=".agentc/bootstrap.sh" spellcheck="false">
                </div>

                <div class="set-row" id="row-respect-entrypoint" data-tab="advanced" data-expert="1" data-keywords="respect image entrypoint 入口点">
                  <div class="row-meta">
                    <label class="row-title" for="f-respect-entrypoint" data-i18n="set.respectEntrypoint">保留镜像入口点</label>
                    <div class="row-desc" data-i18n="set.respectEntrypointDesc">跳过 agentc 引导，直接执行自定义镜像自带的 ENTRYPOINT</div>
                  </div>
                  <label class="lib-switch">
                    <input type="checkbox" id="f-respect-entrypoint" name="respect-entrypoint">
                    <span class="lib-switch-track"></span>
                  </label>
                </div>

                <div class="set-row" id="row-acp-bridge" data-tab="advanced" data-expert="1" data-keywords="acp stdio bridge mcp 桥接">
                  <div class="row-meta">
                    <label class="row-title" for="f-acp-bridge" data-i18n="set.acpBridge">ACP 标准流桥接</label>
                    <div class="row-desc" data-i18n="set.acpBridgeDesc">允许在宿主机执行 ACP 客户端传入的 stdio MCP 命令</div>
                  </div>
                  <label class="lib-switch">
                    <input type="checkbox" id="f-acp-bridge" name="acp-bridge">
                    <span class="lib-switch-track"></span>
                  </label>
                </div>

                <div class="set-row" id="row-raw-configs" data-tab="advanced" data-expert="1" data-keywords="configurations presets layers combo 配置 预设 组合 环境">
                  <div class="row-meta">
                    <label class="row-title" for="f-raw-configs" data-i18n="set.rawConfigs">原始配置组合</label>
                    <div class="row-desc" data-i18n="set.rawConfigsDesc">与首页工具环境同步，最后一项决定容器默认启动的 Agent</div>
                  </div>
                  <input id="f-raw-configs" name="configurations" class="set-input" placeholder="node24, claude" spellcheck="false">
                </div>

                <div class="set-row" id="row-image" data-tab="advanced" data-expert="1" data-keywords="container image ghcr 镜像">
                  <div class="row-meta">
                    <label class="row-title" for="f-image" data-i18n="set.image">原始容器镜像</label>
                    <div class="row-desc" data-i18n="set.imageDesc">与首页镜像选择同步，留空使用默认基础镜像</div>
                  </div>
                  <input id="f-image" name="image" class="set-input" placeholder="ghcr.io/laosb/claudec:latest" spellcheck="false">
                </div>

                <div class="set-row" id="row-docker-runtime" data-tab="advanced" data-expert="1" data-keywords="docker runtime oci runsc kata runc 运行时">
                  <div class="row-meta">
                    <label class="row-title" for="f-docker-runtime" data-i18n="set.dockerRuntime">Docker OCI 运行时</label>
                    <div class="row-desc" data-i18n="set.dockerRuntimeDesc">仅切换为 Docker 引擎时生效（如 runsc、kata）；Apple 虚拟机下无效</div>
                  </div>
                  <input id="f-docker-runtime" name="docker-runtime" class="set-input set-input-sm" placeholder="runsc" spellcheck="false">
                </div>
              </div>
            </div>

            <div class="list" id="set-empty-card" hidden>
              <div class="empty-row" id="set-empty-row" data-i18n="set.noMatch">无匹配设置项</div>
            </div>
          </div>

          <div id="panel-data" hidden>
            <div class="sec-cap" data-i18n="data.profilesCap">账号数据方案 (Profiles)</div>
            <div class="sec-sub" data-i18n="data.profilesDesc">每个方案对应独立的容器 /home/agent 目录，保存登录态与历史对话</div>
            <div class="list" id="data-profiles-list"></div>

            <div class="sec-cap" data-i18n="data.configsCap">官方预设仓库</div>
            <div class="sec-sub" data-i18n="data.configsDesc">内置 Claude / Codex / agy / Node 等自动安装脚本，可随时拉取更新</div>
            <div class="list" id="data-configs-list">
              <div class="data-row" id="row-data-configs">
                <div class="data-main">
                  <span class="dot" id="cfg-dot"></span>
                  <span class="data-name" data-i18n="data.configsRow">官方配置预设</span>
                  <span class="mono-tag" id="cfg-commit">...</span>
                </div>
                <div class="row-actions">
                  <button type="button" class="btn-ghost" id="btn-cfg-finder" data-i18n="data.finder" hidden>访达</button>
                  <button type="button" class="btn-sec" id="btn-cfg-update" data-i18n="data.update">更新</button>
                </div>
              </div>
            </div>

            <div class="sec-cap" data-i18n="data.imagesCap">本地容器镜像缓存</div>
            <div class="sec-sub" data-i18n="data.imagesDesc">本机已下载的 Linux 虚拟机镜像，可清理旧版本释放空间</div>
            <div class="list" id="data-images-list"></div>
          </div>

          <div id="panel-json" hidden>
            <div class="list json-box">
              <div class="json-head">
                <span class="json-path" id="json-path">.agentc/settings.json</span>
                <button type="button" class="btn-sec" id="btn-copy-json" data-i18n="json.copy">复制</button>
              </div>
              <pre class="json-pre"><code id="json-code">{}</code></pre>
            </div>
          </div>

          <div class="set-hint-line" id="foot-hint" hidden></div>
        </div>
      </div>
    </section>

    <section id="view-monitor" hidden>
      <aside class="set-sidebar" aria-label="Monitor navigation">
        <div class="set-nav-sec">
          <div class="set-nav-cap" data-i18n="mon.filterScope">筛选范围</div>
          <button type="button" class="set-nav-ws" id="btn-mon-ws" aria-haspopup="dialog" aria-expanded="false">
            <span class="set-nav-ws-left">
              <svg width="13" height="13" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 4.5A1.5 1.5 0 0 1 3.5 3h2.6a1.5 1.5 0 0 1 1.1.48l.82.9A1 1 0 0 0 8.76 4.7H12.5A1.5 1.5 0 0 1 14 6.2v5.3a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.5v-7Z"/></svg>
              <span class="set-nav-ws-name" id="lbl-mon-ws" data-i18n="mon.allWorkspaces">全部工作区</span>
            </span>
            <svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>
          </button>
          <div class="seg mon-side-win" id="mon-windows" role="group">
            <button type="button" class="seg-btn active" data-win="24h" data-i18n="mon.win24h">24 小时</button>
            <button type="button" class="seg-btn" data-win="7d" data-i18n="mon.win7d">7 天</button>
            <button type="button" class="seg-btn" data-win="all" data-i18n="mon.winAll">全部</button>
          </div>
        </div>

        <div class="set-nav-sep" aria-hidden="true"></div>

        <div class="set-nav-sec" id="mon-tabs" role="tablist">
          <div class="set-nav-cap" data-i18n="mon.viewsCap">监控视图</div>
          <button type="button" class="set-nav-btn active" role="tab" data-mtab="overview">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2.2" y="2.2" width="4.8" height="4.8" rx="1"/><rect x="9" y="2.2" width="4.8" height="4.8" rx="1"/><rect x="2.2" y="9" width="4.8" height="4.8" rx="1"/><rect x="9" y="9" width="4.8" height="4.8" rx="1"/></svg>
            <span data-i18n="mon.tabOverview">总览</span>
            <span class="set-nav-dot" id="mon-nav-live-dot" hidden></span>
          </button>
          <button type="button" class="set-nav-btn" role="tab" data-mtab="network">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="8" cy="8" r="6"/><path d="M2.2 8h11.6M8 2a9.2 9.2 0 0 1 0 12M8 2a9.2 9.2 0 0 0 0 12"/></svg>
            <span data-i18n="mon.tabNetwork">网络与 MCP</span>
            <span class="set-nav-count" id="mon-cnt-net" hidden>0</span>
          </button>
          <button type="button" class="set-nav-btn" role="tab" data-mtab="errors">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 2.4 13.8 13H2.2L8 2.4Z"/><path d="M8 6.4v3.2M8 11.4h.01"/></svg>
            <span data-i18n="mon.tabErrors">报错</span>
            <span class="set-nav-count is-red" id="mon-cnt-err" hidden>0</span>
          </button>
          <button type="button" class="set-nav-btn" role="tab" data-mtab="events">
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2.5 4h11M2.5 8h11M2.5 12h7.5"/></svg>
            <span data-i18n="mon.tabEvents">事件流</span>
            <span class="set-nav-count" id="mon-cnt-evt" hidden>0</span>
          </button>
        </div>

        <div class="mon-side-foot">
          <button type="button" class="btn-sec btn-sec-xs mon-side-act" id="btn-mon-logs" data-i18n="mon.openLogs">打开日志目录</button>
          <button type="button" class="btn-sec btn-sec-xs mon-side-act" id="btn-mon-clear" data-i18n="mon.clearBtn">清空统计日志</button>
        </div>
      </aside>

      <div class="set-main">
        <div class="set-main-inner">
          <div class="set-page-head">
            <div class="set-page-title-row">
              <span class="set-page-title" id="mon-page-title">总览</span>
              <span class="set-scope-pill" id="mon-page-scope">全部工作区 · 24 小时</span>
            </div>
            <div class="set-page-desc" id="mon-page-desc">虚拟机活跃会话、Token 估算与 Skill / MCP 调用概览</div>
          </div>

          <div class="mon-kpis" id="mon-kpis-wrap">
            <div class="mon-kpi">
              <span class="mon-kpi-lbl" data-i18n="mon.kpiVm">运行中 VM</span>
              <span class="mon-kpi-val" id="mon-kpi-vm">0</span>
              <span class="mon-kpi-sub" id="mon-kpi-vm-sub">0 会话</span>
            </div>
            <div class="mon-kpi">
              <span class="mon-kpi-lbl" data-i18n="mon.kpiTokens">Token · 估算</span>
              <span class="mon-kpi-val" id="mon-kpi-tokens">0</span>
              <span class="mon-kpi-sub" id="mon-kpi-cost">$0.00</span>
            </div>
            <div class="mon-kpi">
              <span class="mon-kpi-lbl" data-i18n="mon.kpiSkillMcp">Skill · MCP</span>
              <span class="mon-kpi-val" id="mon-kpi-skillmcp">0</span>
              <span class="mon-kpi-sub" id="mon-kpi-tools-sub">0 工具</span>
            </div>
            <div class="mon-kpi">
              <span class="mon-kpi-lbl" data-i18n="mon.kpiNetErr">报错 · 外联</span>
              <span class="mon-kpi-val" id="mon-kpi-err">0</span>
              <span class="mon-kpi-sub" id="mon-kpi-net-sub">0 请求</span>
            </div>
          </div>

          <div id="mon-body"></div>
        </div>
      </div>
    </section>
  </div>
</main>

<div class="status-pill" id="status" role="status" aria-live="polite" hidden></div>

<div class="pop" id="pop" role="dialog" hidden></div>

<script>
(() => {
  const TOKEN = __AGENTC_TOKEN__;
  const LANG_STORAGE_KEY = 'agentc.ui.lang';

  const KNOWN_AGENTS = [
    {
      id: 'claude',
      name: 'Claude Code',
      svg: '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" aria-hidden="true"><path d="M8 1.6v12.8M1.6 8h12.8M3.45 3.45l9.1 9.1M12.55 3.45l-9.1 9.1"/></svg>'
    },
    {
      id: 'codex',
      name: 'Codex',
      svg: '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 1.8a2.7 2.7 0 0 1 2.4 1.46 2.7 2.7 0 0 1 3.25 3.68 2.7 2.7 0 0 1-.85 4.86 2.7 2.7 0 0 1-4.8 1.4 2.7 2.7 0 0 1-4.8-1.4 2.7 2.7 0 0 1-.85-4.86A2.7 2.7 0 0 1 5.6 3.26 2.7 2.7 0 0 1 8 1.8Z"/><circle cx="8" cy="8" r="2.1"/></svg>'
    },
    {
      id: 'copilot',
      name: 'GitHub Copilot',
      svg: '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3.2 7.2C3.2 4.6 5.1 3 8 3s4.8 1.6 4.8 4.2"/><rect x="1.8" y="6.8" width="12.4" height="6" rx="3"/><path d="M5.9 9.2v1.3M10.1 9.2v1.3"/></svg>'
    },
    {
      id: 'agy',
      name: 'Antigravity',
      svg: '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 2.2 12.8 13.2 8 10.6 3.2 13.2 8 2.2Z"/></svg>'
    }
  ];
  const GENERIC_AGENT_SVG = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2.2" y="2.2" width="11.6" height="11.6" rx="2.6"/><path d="M5.2 6.3 7.3 8l-2.1 1.7M8.6 9.7h2.2"/></svg>';
  const CHEV_DOWN_SVG = '<svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>';
  const CHEV_UP_SVG = '<svg width="11" height="11" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="chev" aria-hidden="true"><path d="M3 7.5 6 4.5l3 3"/></svg>';
  const SLIDERS_SVG = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2.5 4.5h7M12.5 4.5h1M2.5 11.5h1M6.5 11.5h7"/><circle cx="11" cy="4.5" r="1.5"/><circle cx="5" cy="11.5" r="1.5"/></svg>';

  const COMPUTE_TIERS = [
    { id: 'default', cpus: 1, mem: 1536, labelKey: 'home.tierDefault' },
    { id: 'light', cpus: 2, mem: 2048, labelKey: 'home.tierLight' },
    { id: 'rec', cpus: 4, mem: 4096, labelKey: 'home.tierRec' },
    { id: 'perf', cpus: 8, mem: 8192, labelKey: 'home.tierPerf' }
  ];

  const DEFAULT_BASE_IMAGE = 'ghcr.io/laosb/claudec:latest';
  const CHECK_SVG = '<svg class="pop-check" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3.5 8.5 6.5 11.5 12.5 4.75"/></svg>';

  const I18N = {
    zh: {
      'top.backTitle': '返回 (Esc)',
      'top.monitorTitle': '运行监控 (⌘M)',
      'top.settingsTitle': '高级设置 (⌘,)',
      'top.wsAria': '切换工作区目录',
      'top.langTitle': 'Switch to English',
      'top.refreshTitle': '刷新 (⌘R)',
      'top.searchTitle': '查找设置 (⌘K)',
      'ws.current': '工作区',
      'ws.listTitle': '工作区',
      'ws.addBtn': '添加工作区',
      'ws.expandAria': '展开或收起运行参数',
      'ws.pickAgentAria': '选择启动 Agent',
      'ws.advanced': '高级设置',
      'ws.remove': '从列表移除',
      'ws.switch': '切换',
      'ws.recent': '最近工作区',
      'ws.pick': '选择目录...',
      'ws.reveal': '在访达中显示',
      'ws.inputPlaceholder': '输入目录路径...',
      'ws.open': '打开',
      'home.presetBanner': '首次使用需下载 Agent 预设',
      'home.downloadPresets': '下载预设',
      'setup.title': '首次使用需初始化运行环境',
      'setup.prepareBtn': '一键准备',
      'setup.preparingBtn': '准备中...',
      'setup.step.bootstrap': '引导程序',
      'setup.step.presets': 'Agent 预设',
      'setup.step.kernel': 'Linux 内核',
      'setup.step.image': '基础镜像',
      'setup.runningStep': '正在准备 {step}（首次下载约需 1–2 分钟）...',
      'setup.done': '运行环境已准备就绪',
      'home.downloading': '下载中...',
      'home.recommendedBadge': '推荐',
      'home.issueMount': '失效挂载目录: {path}',
      'home.issueBootstrap': '失效启动脚本: {path}',
      'home.issueMore': ' 等 {total} 项',
      'home.fixIssues': '一键移除',
      'home.guardCap': '检测到失效路径',
      'home.guardFixLaunch': '移除失效路径并启动',
      'home.guardLaunchAnyway': '直接启动',
      'home.defaultChip': '默认',
      'home.setDefault': '设为默认',
      'home.launch': '启动',
      'home.launching': '启动中...',
      'home.showMoreAgents': '显示其余 {count} 个',
      'home.hideMoreAgents': '收起',
      'home.subCap': '运行参数',
      'home.baseImage': '镜像',
      'home.imageOfficialPill': '官方通用',
      'home.imageOfficialTitle': '官方通用镜像',
      'home.imageOfficialDesc': 'ghcr.io/laosb/claudec:latest · 预装 Git 与标准区域环境',
      'home.imageCachedCap': '本地已缓存',
      'home.imageInputPlaceholder': '输入镜像，如 python:3.12',
      'home.imageUse': '使用',
      'home.envCombo': '环境',
      'home.envStandardPill': '标准轻量',
      'home.envNodePill': 'Node 24 增强',
      'home.envCustomPill': '自定义 ({count})',
      'home.envStandardTitle': '标准轻量',
      'home.envStandardDesc': '基础隔离容器与网络工具，启动最快',
      'home.envNodeTitle': '全栈 & MCP 增强',
      'home.envNodeDesc': '内置 Node.js 24 与 npx，支持前端工程与本地 MCP 插件',
      'home.envCustomTitle': '自定义组合 ({layers})',
      'home.envCustomSettings': '自定义配置预设...',
      'home.compute': '算力',
      'home.computeFmt': '{cpus} 核 · {mem}G',
      'home.tierDefault': '默认 · 1 核 1.5G',
      'home.tierLight': '轻量 · 2 核 2G',
      'home.tierRec': '推荐 · 4 核 4G',
      'home.tierPerf': '高性能 · 8 核 8G',
      'home.terminal': '终端',
      'home.shellBtn': '容器 Shell',
      'term.systemTerminal': '系统终端',
      'term.copyOnly': '仅复制命令',
      'home.profiles': '配置方案',
      'home.profileBtnFmt': '方案 · {name}',
      'home.newProfile': '新建',
      'home.newProfilePlaceholder': '输入新方案名',
      'foot.copyCmdTitle': '点击复制启动命令',
      'status.saved': '已自动保存',
      'status.savedNext': '已保存 · 下次启动生效',
      'status.issuesFixed': '已移除失效路径',
      'status.copiedCmd': '已复制命令',
      'status.copiedLaunchCmd': '已复制启动命令',
      'status.copied': '已复制',
      'status.copyFailed': '复制失败',
      'status.launchedInTerminal': '已在 {terminal} 启动 {target}',
      'status.switchedWs': '已切换至 {name}',
      'status.profileCreated': '已创建方案 {name}',
      'status.profileDeleted': '已删除方案 {name}',
      'status.configsUpdated': '预设仓库已更新',
      'status.imageDeleted': '已删除镜像',
      'status.refreshed': '已同步最新状态',
      'status.revealed': '已在访达中显示',
      'set.globalTitle': '本机全局',
      'set.globalDesc': '账号数据、预设仓库与本地镜像，所有工作区共享',
      'set.globalProxyDesc': '所有工作区共享的虚拟机全局网络出口，无需修改宿主机代理',
      'set.scopeWorkspace': '当前工作区',
      'set.tab.proxy': '全局代理',
      'set.tab.mounts': '文件与环境',
      'set.tab.identity': '伪装与网络',
      'set.tab.advanced': 'MCP 与高级',
      'set.tab.data': '本机资源',
      'set.tab.json': '原始 JSON',
      'set.pageDesc.mounts': '控制当前工作区哪些目录对容器可见，以及注入的环境变量',
      'set.pageDesc.identity': '设置当前工作区容器内的主机名、时区、语言与单独 SOCKS5 覆盖',
      'set.pageDesc.advanced': '配置宿主机 MCP 桥接、Agent 启动参数与底层专家选项',
      'set.pageDesc.json': '只读查看并复制当前工作区的 .agentc/settings.json 原始配置',
      'set.pageDesc.search': '跨全局与当前工作区的全部匹配设置项',
      'set.sec.proxyRoute': '节点与出口链路',
      'set.sec.globalProxy': '虚拟机全局出口（所有工作区共享）',
      'set.sec.files': '目录隔离与挂载',
      'set.sec.env': '环境变量',
      'set.sec.identity': '系统环境伪装（仅当前工作区）',
      'set.sec.wsProxy': '单独 SOCKS5 覆盖（仅关闭全局代理时生效）',
      'set.sec.mcp': '宿主机 MCP 桥接',
      'set.sec.args': 'Agent 启动参数',
      'set.sec.expert': '专家选项（一般无需修改）',
      'set.searchPlaceholder': '查找设置',
      'set.noMatch': '无匹配设置项',
      'set.mountScheme': '挂载路径模式',
      'set.mountSchemeDesc': '工作区在容器内的目录路径，默认映射为 /workspace（隐藏本机用户名）',
      'set.mountScheme.default': '默认 (/workspace)',
      'set.mountScheme.workspace': '/workspace',
      'set.mountScheme.host': '宿主机路径',
      'set.excludes': '排除目录',
      'set.excludesDesc': '用空目录遮蔽敏感文件夹，Agent 无法读取，多个用逗号分隔',
      'set.excludesPlaceholder': '.env, secrets',
      'set.mounts': '额外挂载',
      'set.mountsDesc': '把宿主机其他目录或文件映射进容器，多个用逗号分隔',
      'set.mountsPlaceholder': '~/.gitconfig, ~/docs',
      'set.env': '自定义环境变量',
      'set.envDesc': '仅注入当前工作区容器的键值对，修改后自动保存',
      'set.addEnv': '＋ 添加变量',
      'set.envKeyPlaceholder': 'KEY',
      'set.envValPlaceholder': 'VALUE',
      'set.removeEnvAria': '移除环境变量',
      'set.socks5Proxy': '自定义 SOCKS5 地址',
      'set.socks5ProxyDesc': '仅当「全局代理」关闭时生效，留空则直连',
      'set.proxyMode': '内置全局代理',
      'set.proxyModeDesc': '开启后虚拟机所有出站流量自动走内置 Mihomo，与宿主机分流互不干扰',
      'set.proxyMode.direct': '关闭',
      'set.proxyMode.builtin': '开启',
      'set.proxyMode.custom': '自定义 SOCKS5',
      'set.proxySource': '节点 / 订阅 / YAML',
      'set.proxySourceDesc': '支持 vless/hy2/ss/trojan 链接、机场订阅或本地 Clash YAML 文件',
      'set.proxySourcePlaceholder': '粘贴链接或选择 YAML',
      'set.proxyPickFile': '选 YAML',
      'set.proxyImport': '导入',
      'set.proxyImporting': '导入中...',
      'set.proxyNode': '前置 / 出口节点',
      'set.proxyNodeDesc': '虚拟机出站与 DNS 解析所使用的海外代理节点',
      'set.proxyNodeEmpty': '未导入节点',
      'set.proxyLanding': '链式落地（可选）',
      'set.proxyLandingDesc': '第二跳住宅/ISP 节点，自动通过前置节点中转，对外隐藏机房 IP',
      'set.proxyLandingNone': '不使用',
      'set.proxyLandingPlaceholder': '手动输入 socks5://user:pass@ip:port',
      'set.proxyTestTitle': '连通性测试',
      'set.proxyTestIdle': '模拟虚拟机真实路径验证 DNS 解析与最终出口 IP',
      'set.proxyTestBtn': '测试',
      'set.proxyTesting': '测试中…',
      'set.proxyTestPass': '可用 · DNS {dns}ms · HTTPS {http}ms · 出口 {ip}',
      'set.proxyTestFail': '失败 · {err}',
      'status.proxyImported': '已导入 {count} 个节点并启用全局代理',
      'set.socks5Dns': 'SOCKS5 DNS',
      'set.socks5DnsDesc': '配合自定义 SOCKS5 使用的远端 DNS，留空默认 1.1.1.1:53',
      'set.hostname': '主机名',
      'set.hostnameDesc': '容器内显示的电脑名称，留空默认 dev',
      'set.timezone': '时区',
      'set.timezoneDesc': '容器内系统时区，留空在代理模式下默认 America/Los_Angeles',
      'set.locale': '区域语言',
      'set.localeDesc': '容器内 POSIX 语言，留空在代理模式下默认 en_US.UTF-8',
      'set.rawConfigs': '原始配置组合',
      'set.rawConfigsDesc': '与首页工具环境同步，最后一项决定容器默认启动的 Agent',
      'set.image': '原始容器镜像',
      'set.imageDesc': '与首页镜像选择同步，留空使用默认基础镜像',
      'set.dockerRuntime': 'Docker OCI 运行时',
      'set.dockerRuntimeDesc': '仅切换为 Docker 引擎时生效（如 runsc、kata）；Apple 虚拟机下无效',
      'set.bootstrap': '启动初始化脚本',
      'set.bootstrapDesc': '容器就绪后、主 Agent 运行前执行的自定义脚本路径',
      'set.respectEntrypoint': '保留镜像入口点',
      'set.respectEntrypointDesc': '跳过 agentc 引导，直接执行自定义镜像自带的 ENTRYPOINT',
      'set.defaultArgs': '默认参数',
      'set.defaultArgsDesc': '启动时未额外传参才使用的默认参数，逗号分隔',
      'set.additionalArgs': '附加参数',
      'set.additionalArgsDesc': '每次启动都会固定追加的命令行参数，逗号分隔',
      'set.mcpUpstream': 'MCP 代理上游',
      'set.mcpUpstreamDesc': '把宿主机本地 HTTP MCP 服务安全转发进容器（不需要可留空）',
      'set.mcpPort': '容器内 MCP 端口',
      'set.mcpPortDesc': '容器里访问 mcp.internal 时使用的端口，默认 3426',
      'set.mcpAlias': 'MCP 脱敏主机名',
      'set.mcpAliasDesc': '在 MCP 返回内容里替换本机真实电脑名，防止泄露宿主机身份',
      'set.acpBridge': 'ACP 标准流桥接',
      'set.acpBridgeDesc': '允许在宿主机执行 ACP 客户端传入的 stdio MCP 命令',
      'data.profilesCap': '账号数据方案 (Profiles)',
      'data.profilesDesc': '每个方案对应独立的容器 /home/agent 目录，保存登录态与历史对话',
      'data.profilesEmpty': '暂无已保存方案',
      'data.configsCap': '官方预设仓库',
      'data.configsDesc': '内置 Claude / Codex / agy / Node 等自动安装脚本，可随时拉取更新',
      'data.configsRow': '官方配置预设',
      'data.notCloned': '未下载',
      'data.update': '更新',
      'data.updating': '更新中...',
      'data.imagesCap': '本地容器镜像缓存',
      'data.imagesDesc': '本机已下载的 Linux 虚拟机镜像，可清理旧版本释放空间',
      'data.imagesEmpty': '暂无托管镜像',
      'data.dockerNotice': 'Docker 运行时请通过 docker images 管理镜像',
      'data.finder': '访达',
      'data.delete': '删除',
      'data.confirm': '确认',
      'data.copy': '复制',
      'json.copy': '复制',
      'err.requestFailed': '请求失败 ({status})',
      'err.mcpUpstreamRequired': '设置 MCP 端口或别名时需先填写上游地址',
      'mon.running': '运行中',
      'mon.exited': '已退出',
      'mon.failed': '异常',
      'mon.allWorkspaces': '全部工作区',
      'mon.win24h': '24 小时',
      'mon.win7d': '7 天',
      'mon.winAll': '全部',
      'mon.kpiVm': '运行中 VM',
      'mon.kpiTokens': 'Token · 估算',
      'mon.kpiSkillMcp': 'Skill · MCP',
      'mon.kpiNetErr': '报错 · 外联',
      'mon.sessionsFmt': '{count} 会话',
      'mon.toolsFmt': '{count} 工具调用',
      'mon.netFmt': '{count} 外联',
      'mon.tabOverview': '总览',
      'mon.tabNetwork': '网络与 MCP',
      'mon.tabErrors': '报错',
      'mon.tabEvents': '事件流',
      'mon.secSessions': '虚拟机会话',
      'mon.secSkills': 'Skill 使用',
      'mon.secMcp': 'MCP 工具调用',
      'mon.secDomains': '外联域名与连接',
      'mon.emptySessions': '暂无虚拟机运行记录，从首页启动后会实时显示',
      'mon.emptySkills': '该时间段内暂无 Skill 调用记录',
      'mon.emptyMcp': '该时间段内暂无 MCP 调用记录',
      'mon.emptyDomains': '暂无外联请求记录（开启 SOCKS5 代理模式后自动采集域名与连接）',
      'mon.emptyErrors': '该时间段内无报错记录',
      'mon.emptyEvents': '暂无活动事件',
      'mon.openLogs': '打开日志目录',
      'mon.clearBtn': '清空统计日志',
      'mon.filterScope': '筛选范围',
      'mon.viewsCap': '监控视图',
      'mon.desc.overview': '虚拟机活跃会话、Token 估算与 Skill / MCP 调用概览，点击任意行展开详情',
      'mon.desc.network': '虚拟机外联域名、实际代理出口链路与 MCP 工具调用记录，按最新时间排序',
      'mon.desc.errors': '虚拟机运行、网络代理、MCP 与 Agent 工具执行产生的全部报错',
      'mon.desc.events': '按时间倒序汇总的实时活动事件流，可按分类筛选并展开复制原始调试信息',
      'mon.cleared': '已清空统计日志',
      'mon.debugTitle': '调试详情',
      'mon.copyDetail': '复制',
      'mon.copied': '已复制详情',
      'mon.filterAll': '全部',
      'mon.filterNetwork': '网络',
      'mon.filterDns': 'DNS',
      'mon.filterMcp': 'MCP',
      'mon.filterSkill': 'Skill',
      'mon.filterError': '报错',
      'mon.filterSession': '会话'
    },
    en: {
      'top.backTitle': 'Back (Esc)',
      'top.monitorTitle': 'Activity Monitor (⌘M)',
      'top.settingsTitle': 'Settings (⌘,)',
      'top.wsAria': 'Switch workspace folder',
      'top.langTitle': '切换为中文',
      'top.refreshTitle': 'Refresh (⌘R)',
      'top.searchTitle': 'Find settings (⌘K)',
      'ws.current': 'Workspace',
      'ws.listTitle': 'Workspaces',
      'ws.addBtn': 'Add Folder',
      'ws.expandAria': 'Toggle run parameters',
      'ws.pickAgentAria': 'Choose agent to launch',
      'ws.advanced': 'Advanced',
      'ws.remove': 'Remove',
      'ws.switch': 'Switch',
      'ws.recent': 'Recent workspaces',
      'ws.pick': 'Choose Folder...',
      'ws.reveal': 'Reveal in Finder',
      'ws.inputPlaceholder': 'Workspace path...',
      'ws.open': 'Open',
      'home.presetBanner': 'Download agent presets before first launch',
      'home.downloadPresets': 'Download presets',
      'setup.title': 'Initial environment setup required',
      'setup.prepareBtn': 'Prepare All',
      'setup.preparingBtn': 'Preparing...',
      'setup.step.bootstrap': 'Bootstrap',
      'setup.step.presets': 'Presets',
      'setup.step.kernel': 'Linux Kernel',
      'setup.step.image': 'Base Image',
      'setup.runningStep': 'Installing {step} (first-time download may take 1-2 min)...',
      'setup.done': 'Environment is ready',
      'home.downloading': 'Downloading...',
      'home.recommendedBadge': 'Recommended',
      'home.issueMount': 'Missing mount: {path}',
      'home.issueBootstrap': 'Missing bootstrap: {path}',
      'home.issueMore': ' (+{extra} more)',
      'home.fixIssues': 'Remove',
      'home.guardCap': 'Missing paths detected',
      'home.guardFixLaunch': 'Fix & launch',
      'home.guardLaunchAnyway': 'Launch anyway',
      'home.defaultChip': 'Default',
      'home.setDefault': 'Set default',
      'home.launch': 'Launch',
      'home.launching': 'Launching...',
      'home.showMoreAgents': 'Show {count} more',
      'home.hideMoreAgents': 'Hide',
      'home.subCap': 'Environment',
      'home.baseImage': 'Image',
      'home.imageOfficialPill': 'Official default',
      'home.imageOfficialTitle': 'Official universal image',
      'home.imageOfficialDesc': 'Prebuilt with Git, certs, and en_US.UTF-8 locale',
      'home.imageCachedCap': 'Cached locally',
      'home.imageInputPlaceholder': 'Custom image, e.g. python:3.12',
      'home.imageUse': 'Use',
      'home.envCombo': 'Preset',
      'home.envStandardPill': 'Standard',
      'home.envNodePill': 'Node 24 & MCP',
      'home.envCustomPill': 'Custom ({count})',
      'home.envStandardTitle': 'Standard',
      'home.envStandardDesc': 'Base isolated container and network tools, fastest startup',
      'home.envNodeTitle': 'Node 24 & MCP',
      'home.envNodeDesc': 'Includes Node.js 24 and npx for frontend builds and local MCP servers',
      'home.envCustomTitle': 'Custom ({layers})',
      'home.envCustomSettings': 'Custom in Settings...',
      'home.compute': 'Compute',
      'home.computeFmt': '{cpus} CPU · {mem}G',
      'home.tierDefault': 'Default · 1 CPU 1.5G',
      'home.tierLight': 'Light · 2 CPU 2G',
      'home.tierRec': 'Recommended · 4 CPU 4G',
      'home.tierPerf': 'Performance · 8 CPU 8G',
      'home.terminal': 'Terminal',
      'home.shellBtn': 'Shell',
      'term.systemTerminal': 'Terminal',
      'term.copyOnly': 'Copy command',
      'home.profiles': 'Profiles',
      'home.profileBtnFmt': 'Profile · {name}',
      'home.newProfile': 'New',
      'home.newProfilePlaceholder': 'New profile name',
      'foot.copyCmdTitle': 'Click to copy launch command',
      'status.saved': 'Saved',
      'status.savedNext': 'Saved · applies on next launch',
      'status.issuesFixed': 'Removed missing paths',
      'status.copiedCmd': 'Copied command',
      'status.copiedLaunchCmd': 'Copied launch command',
      'status.copied': 'Copied',
      'status.copyFailed': 'Copy failed',
      'status.launchedInTerminal': 'Launched {target} in {terminal}',
      'status.switchedWs': 'Switched to {name}',
      'status.profileCreated': 'Created profile {name}',
      'status.profileDeleted': 'Deleted profile {name}',
      'status.configsUpdated': 'Presets updated',
      'status.imageDeleted': 'Deleted image',
      'status.refreshed': 'Refreshed',
      'status.revealed': 'Revealed in Finder',
      'set.globalTitle': 'Global',
      'set.globalDesc': 'Profiles, presets, and cached images shared across workspaces',
      'set.globalProxyDesc': 'VM-only global proxy shared across all workspaces without touching host proxy',
      'set.scopeWorkspace': 'Workspace',
      'set.tab.proxy': 'Global Proxy',
      'set.tab.mounts': 'Files & Env',
      'set.tab.identity': 'Persona',
      'set.tab.advanced': 'MCP & Adv',
      'set.tab.data': 'Resources',
      'set.tab.json': 'Raw JSON',
      'set.pageDesc.mounts': 'Control which directories are visible to the container and custom env vars',
      'set.pageDesc.identity': 'Configure guest hostname, timezone, locale, and per-workspace SOCKS5 override',
      'set.pageDesc.advanced': 'Host MCP bridge, default launch arguments, and expert container options',
      'set.pageDesc.json': 'Inspect and copy the current workspace .agentc/settings.json',
      'set.pageDesc.search': 'Matching settings across global and current workspace scopes',
      'set.sec.proxyRoute': 'Nodes & exit route',
      'set.sec.globalProxy': 'VM global exit (shared across all workspaces)',
      'set.sec.files': 'Directory isolation & mounts',
      'set.sec.env': 'Environment variables',
      'set.sec.identity': 'Guest persona (current workspace only)',
      'set.sec.wsProxy': 'Per-workspace SOCKS5 override (used only when Global Proxy is off)',
      'set.sec.mcp': 'Host MCP bridge',
      'set.sec.args': 'Agent launch arguments',
      'set.sec.expert': 'Expert options (rarely needed)',
      'set.searchPlaceholder': 'Find setting',
      'set.noMatch': 'No matching settings',
      'set.mountScheme': 'Mount path scheme',
      'set.mountSchemeDesc': 'How the workspace path appears inside the container (default /workspace hides host username)',
      'set.mountScheme.default': 'Default (/workspace)',
      'set.mountScheme.workspace': '/workspace',
      'set.mountScheme.host': 'Host path',
      'set.excludes': 'Excluded folders',
      'set.excludesDesc': 'Mask sensitive subdirectories with empty overlays, comma-separated',
      'set.excludesPlaceholder': '.env, secrets',
      'set.mounts': 'Additional mounts',
      'set.mountsDesc': 'Map extra host directories or files into the container, comma-separated',
      'set.mountsPlaceholder': '~/.gitconfig, ~/docs',
      'set.env': 'Custom environment variables',
      'set.envDesc': 'Key-value pairs injected only into this workspace container',
      'set.addEnv': '+ Add variable',
      'set.envKeyPlaceholder': 'KEY',
      'set.envValPlaceholder': 'VALUE',
      'set.removeEnvAria': 'Remove variable',
      'set.socks5Proxy': 'Custom SOCKS5 address',
      'set.socks5ProxyDesc': 'Active only when Global Proxy is off; leave blank for direct connection',
      'set.proxyMode': 'Built-in global proxy',
      'set.proxyModeDesc': 'Routes all VM traffic through bundled Mihomo without modifying host proxy rules',
      'set.proxyMode.direct': 'Off',
      'set.proxyMode.builtin': 'On',
      'set.proxyMode.custom': 'Custom SOCKS5',
      'set.proxySource': 'Node / Sub / YAML',
      'set.proxySourceDesc': 'Paste vless/hy2/ss/trojan links, subscription URL, or pick a local Clash YAML',
      'set.proxySourcePlaceholder': 'Paste link or pick YAML',
      'set.proxyPickFile': 'YAML…',
      'set.proxyImport': 'Import',
      'set.proxyImporting': 'Importing...',
      'set.proxyNode': 'Primary / exit node',
      'set.proxyNodeDesc': 'Overseas proxy node used for VM traffic and DNS resolution',
      'set.proxyNodeEmpty': 'No nodes imported',
      'set.proxyLanding': 'Chained landing (optional)',
      'set.proxyLandingDesc': 'Second-hop residential/ISP node tunneled through the primary node',
      'set.proxyLandingNone': 'None',
      'set.proxyLandingPlaceholder': 'Or socks5://user:pass@ip:port',
      'set.proxyTestTitle': 'Connectivity test',
      'set.proxyTestIdle': 'Probe VM DNS resolution and final exit IP',
      'set.proxyTestBtn': 'Test',
      'set.proxyTesting': 'Testing…',
      'set.proxyTestPass': 'OK · DNS {dns}ms · HTTPS {http}ms · Exit {ip}',
      'set.proxyTestFail': 'Failed · {err}',
      'status.proxyImported': 'Imported {count} node(s) and enabled global proxy',
      'set.socks5Dns': 'SOCKS5 DNS',
      'set.socks5DnsDesc': 'Upstream DNS tunneled over custom SOCKS5 (default 1.1.1.1:53)',
      'set.hostname': 'Hostname',
      'set.hostnameDesc': 'Machine name inside the container (default dev)',
      'set.timezone': 'Timezone',
      'set.timezoneDesc': 'Guest IANA timezone (defaults to America/Los_Angeles in proxy mode)',
      'set.locale': 'Locale',
      'set.localeDesc': 'Guest POSIX locale (defaults to en_US.UTF-8 in proxy mode)',
      'set.rawConfigs': 'Raw configurations',
      'set.rawConfigsDesc': 'Synced with Home presets; last entry sets the default container entrypoint',
      'set.image': 'Raw container image',
      'set.imageDesc': 'Synced with Home image picker; leave blank for default image',
      'set.dockerRuntime': 'Docker OCI runtime',
      'set.dockerRuntimeDesc': 'Used only with Docker engine (e.g. runsc, kata); ignored under Apple VM',
      'set.bootstrap': 'Bootstrap script',
      'set.bootstrapDesc': 'Custom init script executed inside the container before the main agent',
      'set.respectEntrypoint': 'Respect image entrypoint',
      'set.respectEntrypointDesc': 'Skip agentc bootstrap and run the image ENTRYPOINT directly',
      'set.defaultArgs': 'Default arguments',
      'set.defaultArgsDesc': 'Fallback CLI arguments when none are passed, comma-separated',
      'set.additionalArgs': 'Additional arguments',
      'set.additionalArgsDesc': 'CLI arguments appended to every launch, comma-separated',
      'set.mcpUpstream': 'MCP proxy upstream',
      'set.mcpUpstreamDesc': 'Forward a local host HTTP MCP server into the container (leave blank if unused)',
      'set.mcpPort': 'Container MCP port',
      'set.mcpPortDesc': 'Port exposed on mcp.internal inside the container (default 3426)',
      'set.mcpAlias': 'MCP alias hostname',
      'set.mcpAliasDesc': 'Neutral hostname replacing the real Mac name in MCP responses',
      'set.acpBridge': 'ACP stdio bridge',
      'set.acpBridgeDesc': 'Allow executing client-provided stdio MCP commands on the host',
      'data.profilesCap': 'Account profiles',
      'data.profilesDesc': 'Isolated /home/agent directories storing logins, credentials, and chat history',
      'data.profilesEmpty': 'No saved profiles',
      'data.configsCap': 'Preset repository',
      'data.configsDesc': 'Official install scripts for Claude, Codex, agy, Node, and toolchains',
      'data.configsRow': 'Agent configurations',
      'data.notCloned': 'Not cloned',
      'data.update': 'Update',
      'data.updating': 'Updating...',
      'data.imagesCap': 'Local container images',
      'data.imagesDesc': 'Cached Linux VM images on disk; remove unused tags to free space',
      'data.imagesEmpty': 'No managed images',
      'data.dockerNotice': 'Docker runtime manages images via docker images',
      'data.finder': 'Finder',
      'data.delete': 'Delete',
      'data.confirm': 'Confirm',
      'data.copy': 'Copy',
      'json.copy': 'Copy',
      'err.requestFailed': 'Request failed ({status})',
      'err.mcpUpstreamRequired': 'MCP proxy upstream URL is required when port or alias is set',
      'mon.running': 'Running',
      'mon.exited': 'Exited',
      'mon.failed': 'Error',
      'mon.allWorkspaces': 'All Workspaces',
      'mon.win24h': '24h',
      'mon.win7d': '7d',
      'mon.winAll': 'All',
      'mon.kpiVm': 'Active VMs',
      'mon.kpiTokens': 'Tokens · Est.',
      'mon.kpiSkillMcp': 'Skill · MCP',
      'mon.kpiNetErr': 'Errors · Net',
      'mon.sessionsFmt': '{count} sessions',
      'mon.toolsFmt': '{count} tool calls',
      'mon.netFmt': '{count} outbound',
      'mon.tabOverview': 'Overview',
      'mon.tabNetwork': 'Network & MCP',
      'mon.tabErrors': 'Errors',
      'mon.tabEvents': 'Events',
      'mon.secSessions': 'VM Sessions',
      'mon.secSkills': 'Skills Used',
      'mon.secMcp': 'MCP Calls',
      'mon.secDomains': 'Outbound Domains & Connections',
      'mon.emptySessions': 'No VM sessions yet. Launch an agent from Home to track live runs.',
      'mon.emptySkills': 'No Skill invocations in this window',
      'mon.emptyMcp': 'No MCP calls in this window',
      'mon.emptyDomains': 'No outbound network events yet (recorded automatically in SOCKS5 mode)',
      'mon.emptyErrors': 'No errors recorded in this window',
      'mon.emptyEvents': 'No activity events yet',
      'mon.openLogs': 'Open logs folder',
      'mon.clearBtn': 'Clear logs',
      'mon.filterScope': 'Filter',
      'mon.viewsCap': 'Views',
      'mon.desc.overview': 'Active VM sessions, token estimates, and Skill / MCP usage. Click any row for debug details.',
      'mon.desc.network': 'Outbound domains, proxy exit routes, and MCP tool calls sorted by latest activity.',
      'mon.desc.errors': 'All recorded errors from VM lifecycle, network proxy, MCP, and agent tools.',
      'mon.desc.events': 'Chronological event stream filterable by category with expandable debug details.',
      'mon.cleared': 'Monitor logs cleared',
      'mon.debugTitle': 'Debug detail',
      'mon.copyDetail': 'Copy',
      'mon.copied': 'Copied detail',
      'mon.filterAll': 'All',
      'mon.filterNetwork': 'Network',
      'mon.filterDns': 'DNS',
      'mon.filterMcp': 'MCP',
      'mon.filterSkill': 'Skill',
      'mon.filterError': 'Error',
      'mon.filterSession': 'Session'
    }
  };

  function detectInitialLang() {
    try {
      const saved = localStorage.getItem(LANG_STORAGE_KEY);
      if (saved === 'zh' || saved === 'en') return saved;
    } catch {}
    const nav = (navigator.language || '').toLowerCase();
    return nav.startsWith('zh') ? 'zh' : 'en';
  }

  const state = {
    lang: detectInitialLang(),
    activeView: 'agents',
    activeTab: 'proxy',
    showExpertSettings: false,
    overview: null,
    workspaces: null,
    saved: {},
    draft: {},
    projectExists: false,
    projectSettingsPath: '.agentc/settings.json',
    projectIssues: [],
    availableConfigs: [],
    configItems: [],
    availableProfiles: [],
    profiles: [],
    configsData: null,
    configsLoaded: false,
    imagesData: null,
    images: [],
    terminals: [{ id: 'copy', name: 'Copy command', installed: true, recommended: false }],
    selectedTerminal: 'copy',
    expandedWorkspace: null,
    agentsExpanded: false,
    monitorData: null,
    monitorWindow: '24h',
    monitorWorkspace: '',
    monitorTab: 'overview',
    monitorTimer: null,
    setupData: null,
    setupTimer: null,
    proxyData: null,
    proxyModeOverride: null,
    confirmDeleteProfile: null,
    confirmDeleteImage: null,
    popKind: null,
    popAnchor: null,
    popAlignRight: false,
    popRender: null,
    activeHintRow: null,
    saveSeq: 0,
    statusTimer: null
  };

  const $ = (id) => document.getElementById(id);

  function t(key, vars) {
    const dict = I18N[state.lang] || I18N.en;
    let str = dict[key] !== undefined ? dict[key] : (I18N.en[key] !== undefined ? I18N.en[key] : key);
    if (vars) {
      Object.keys(vars).forEach((k) => {
        str = str.replace(new RegExp('\\{' + k + '\\}', 'g'), String(vars[k]));
      });
    }
    return str;
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function basename(path) {
    if (!path) return 'workspace';
    const cleaned = path.replace(/\/+$/, '');
    if (!cleaned) return '/';
    const idx = cleaned.lastIndexOf('/');
    return idx >= 0 ? cleaned.slice(idx + 1) : cleaned;
  }

  function shortenHomePath(rawPath) {
    if (!rawPath) return '~';
    const cleaned = String(rawPath).replace(/\/+$/, '') || '/';
    const homeMatch = cleaned.match(/^\/(?:Users|home)\/[^/]+(?=\/|$)/);
    if (homeMatch) {
      const rest = cleaned.slice(homeMatch[0].length);
      return rest ? '~' + rest : '~';
    }
    return cleaned;
  }

  function cloneSettings(obj) {
    return JSON.parse(JSON.stringify(obj || {}));
  }

  function cleanForJSON(value) {
    if (Array.isArray(value)) return value.map(cleanForJSON);
    if (value && typeof value === 'object') {
      const out = {};
      Object.keys(value).sort().forEach((k) => {
        const v = value[k];
        if (v === null || v === undefined) return;
        const cleaned = cleanForJSON(v);
        if (cleaned && typeof cleaned === 'object' && !Array.isArray(cleaned) && Object.keys(cleaned).length === 0) {
          return;
        }
        out[k] = cleaned;
      });
      return out;
    }
    return value;
  }

  function parseCsvList(raw) {
    return String(raw || '')
      .split(/[,\n]/)
      .map((s) => s.trim())
      .filter(Boolean);
  }

  function formatGiB(mib) {
    const gib = mib / 1024;
    return Number.isInteger(gib) ? String(gib) : gib.toFixed(1);
  }

  function pulseFlash(el) {
    if (!el) return;
    el.classList.remove('flash');
    void el.offsetWidth;
    el.classList.add('flash');
  }

  function setStatus(msg, isError = false) {
    const el = $('status');
    clearTimeout(state.statusTimer);
    const text = msg || '';
    el.textContent = text;
    el.hidden = !text;
    el.classList.toggle('err', Boolean(isError && text));
    if (text && !isError) {
      state.statusTimer = setTimeout(() => {
        if (!el.classList.contains('err')) {
          el.textContent = '';
          el.hidden = true;
        }
      }, 2400);
    }
  }

  async function api(path, options = {}) {
    const headers = Object.assign({ 'X-Agentc-Token': TOKEN }, options.headers || {});
    if (options.body && !headers['Content-Type']) {
      headers['Content-Type'] = 'application/json';
    }
    const res = await fetch(path, Object.assign({}, options, { headers }));
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      throw new Error(data.error || t('err.requestFailed', { status: res.status }));
    }
    return data;
  }

  async function copyText(text, statusKey = 'status.copied') {
    try {
      await navigator.clipboard.writeText(text);
      setStatus(t(statusKey));
    } catch {
      setStatus(t('status.copyFailed'), true);
    }
  }

  function isTopbarControl(target) {
    const el = target && target.nodeType === 1 ? target : target && target.parentElement;
    return Boolean(el && el.closest && el.closest('button, input, a'));
  }

  $('topbar').addEventListener('mousedown', (e) => {
    if (e.button === 0 && !isTopbarControl(e.target)) {
      window.webkit?.messageHandlers?.windowDrag?.postMessage({ clicks: e.detail });
    }
  });

  document.addEventListener('animationend', (e) => {
    if (e.animationName === 'flash' && e.target.classList) {
      e.target.classList.remove('flash');
    }
  });

  function getDraftAgent() {
    if (!state.draft.agent || typeof state.draft.agent !== 'object') {
      state.draft.agent = {};
    }
    return state.draft.agent;
  }

  function getSavedAgent() {
    return (state.saved && state.saved.agent) || {};
  }

  function getInteractiveAgents() {
    const list = KNOWN_AGENTS.slice();
    const seen = new Set(list.map((a) => a.id));
    (state.configItems || []).forEach((item) => {
      if (item && item.isInteractiveAgent === true && item.name && !seen.has(item.name)) {
        seen.add(item.name);
        list.push({
          id: item.name,
          name: item.name,
          svg: GENERIC_AGENT_SVG
        });
      }
    });
    return list;
  }

  function isInteractiveAgentId(id) {
    if (!id) return false;
    if (KNOWN_AGENTS.some((a) => a.id === id)) return true;
    return (state.configItems || []).some((item) => item && item.name === id && item.isInteractiveAgent === true);
  }

  function parseConfigurations(rawConfigs) {
    const list = Array.isArray(rawConfigs) ? rawConfigs.filter(Boolean) : [];
    let primaryAgent = 'claude';
    for (let i = list.length - 1; i >= 0; i--) {
      if (isInteractiveAgentId(list[i])) {
        primaryAgent = list[i];
        break;
      }
    }
    const envLayers = [];
    list.forEach((name) => {
      if (name !== 'curl' && !isInteractiveAgentId(name) && !envLayers.includes(name)) {
        envLayers.push(name);
      }
    });
    return { primaryAgent, envLayers };
  }

  function getPrimaryAgent() {
    return parseConfigurations(getDraftAgent().configurations).primaryAgent;
  }

  function getEnvLayers() {
    return parseConfigurations(getDraftAgent().configurations).envLayers;
  }

  function getEnvComboKind(layers) {
    if (!layers.length) return 'standard';
    if (layers.length === 1 && (layers[0] === 'node24' || layers[0] === 'node')) return 'node24';
    return 'custom';
  }

  function buildOrderedConfigs(envLayers, targetAgent) {
    const cleanLayers = (envLayers || []).filter((c) => c && c !== 'curl' && !isInteractiveAgentId(c));
    return cleanLayers.concat([targetAgent || 'claude']);
  }

  function applyConfigurations(envLayers, targetAgent) {
    const a = getDraftAgent();
    const savedConfigs = getSavedAgent().configurations;
    const ordered = buildOrderedConfigs(envLayers, targetAgent);
    if (ordered.length === 1 && ordered[0] === 'claude' && !state.projectExists && !savedConfigs) {
      a.configurations = null;
    } else {
      a.configurations = ordered;
    }
  }

  function formatImagePillLabel(rawImage) {
    const img = String(rawImage || '').trim();
    if (!img || sameImageRef(img, DEFAULT_BASE_IMAGE)) {
      return { text: t('home.imageOfficialPill'), title: DEFAULT_BASE_IMAGE, isCustom: false };
    }
    let label = img;
    if (label.length > 18) {
      if (label.startsWith('docker.io/library/')) {
        label = label.slice('docker.io/library/'.length);
      } else if (/^ghcr\.io\/[^/]+\/.+/.test(label)) {
        label = label.replace(/^ghcr\.io\/[^/]+\//, '');
      } else if (label.startsWith('ghcr.io/')) {
        label = label.slice('ghcr.io/'.length);
      }
    }
    return { text: label, title: img, isCustom: true };
  }

  function terminalDisplayName(termId) {
    if (termId === 'terminal') return t('term.systemTerminal');
    if (termId === 'copy') return t('term.copyOnly');
    const found = (state.terminals || []).find((item) => item && item.id === termId);
    if (found && found.name) return found.name;
    const fallback = {
      rex: 'Rex',
      ghostty: 'Ghostty',
      iterm2: 'iTerm2',
      kitty: 'kitty',
      wezterm: 'WezTerm',
      alacritty: 'Alacritty',
      rio: 'Rio',
      warp: 'Warp',
      cmux: 'cmux',
      tabby: 'Tabby',
      hyper: 'Hyper',
      wave: 'Wave',
      windterm: 'WindTerm',
      electerm: 'Electerm'
    };
    return fallback[termId] || termId;
  }

  function stripBrokenProjectPaths() {
    const issues = state.projectIssues || [];
    if (!issues.length) return;
    const missingMounts = new Set(
      issues.filter((i) => i.kind === 'missing_mount').map((i) => i.rawValue)
    );
    const hasMissingBootstrap = issues.some((i) => i.kind === 'missing_bootstrap');
    const a = getDraftAgent();
    if (missingMounts.size && Array.isArray(a.additionalMounts)) {
      const kept = a.additionalMounts.filter((m) => !missingMounts.has(m));
      a.additionalMounts = kept.length ? kept : null;
    }
    if (hasMissingBootstrap) {
      a.bootstrap = null;
    }
  }

  function buildPayload(sourceSettings) {
    const baseAgent = Object.assign({}, getSavedAgent());
    const srcAgent = (sourceSettings && sourceSettings.agent) || {};
    const mergedAgent = Object.assign(baseAgent, srcAgent);
    const docker = sourceSettings && sourceSettings.docker && sourceSettings.docker.runtime
      ? { runtime: sourceSettings.docker.runtime }
      : null;
    return { agent: mergedAgent, docker };
  }

  function serializedJSON(settingsObj) {
    return JSON.stringify(cleanForJSON(buildPayload(settingsObj)), null, 2);
  }

  function computeCommandPreview(overrideAgentId) {
    const payload = buildPayload(state.draft);
    const a = payload.agent || {};
    const parts = ['agentc', 'run'];
    const configs = overrideAgentId
      ? buildOrderedConfigs(getEnvLayers(), overrideAgentId)
      : (a.configurations || []);
    if (configs.length && !(configs.length === 1 && configs[0] === 'claude')) {
      parts.push('-c', configs.join(','));
    }
    if (a.profile && a.profile !== 'default') parts.push('-p', a.profile);
    if (a.image && a.image !== 'ghcr.io/laosb/claudec:latest') parts.push('-i', a.image);
    if (a.cpus && a.cpus !== 1) parts.push('--cpus', String(a.cpus));
    if (a.memoryMiB && a.memoryMiB !== 1536) parts.push('--memory-mib', String(a.memoryMiB));
    if (a.hostname && a.hostname !== 'dev') parts.push('--hostname', a.hostname);
    if (a.socks5Proxy) parts.push('--socks5-proxy', a.socks5Proxy);
    if (payload.docker && payload.docker.runtime) parts.push('--docker-runtime', payload.docker.runtime);
    return parts.join(' ');
  }

  async function commitProject(opts = {}) {
    const {
      rowEl = null,
      inputEls = [],
      statusKey = 'status.saved',
      silent = false,
      force = false
    } = opts;

    const draftSnap = serializedJSON(state.draft);
    const savedSnap = serializedJSON(state.saved);
    if (!force && state.projectExists && draftSnap === savedSnap) {
      inputEls.forEach((el) => el && el.classList.remove('is-invalid'));
      if ($('status').classList.contains('err')) setStatus('');
      return true;
    }

    const seq = ++state.saveSeq;
    const settings = buildPayload(state.draft);
    try {
      const d = await api('/api/project', {
        method: 'PUT',
        body: JSON.stringify({ settings })
      });
      if (seq === state.saveSeq) {
        state.saved = cloneSettings(d.settings || {});
        state.draft = cloneSettings(d.settings || {});
        state.projectExists = Boolean(d.exists);
        state.projectSettingsPath = d.settingsPath || '.agentc/settings.json';
        state.projectIssues = Array.isArray(d.issues) ? d.issues : [];
        if (d.availableConfigurations) state.availableConfigs = d.availableConfigurations;
        if (d.availableProfiles) state.availableProfiles = d.availableProfiles;
        inputEls.forEach((el) => el && el.classList.remove('is-invalid'));
        syncUI();
        loadWorkspaces();
        if (rowEl) pulseFlash(rowEl);
        if (!silent) setStatus(t(statusKey));
      }
      return true;
    } catch (err) {
      if (seq === state.saveSeq) {
        state.draft = cloneSettings(state.saved);
        inputEls.forEach((el) => el && el.classList.add('is-invalid'));
        syncUI();
        setStatus(err.message, true);
      }
      return false;
    }
  }

  function positionPop() {
    const pop = $('pop');
    const anchor = state.popAnchor;
    if (pop.hidden || !anchor) return;
    const rect = anchor.getBoundingClientRect();
    const popW = pop.offsetWidth;
    const popH = pop.offsetHeight;
    let top = rect.bottom + 5;
    let flippedAbove = false;
    if (top + popH > window.innerHeight - 8) {
      top = Math.max(8, rect.top - popH - 5);
      flippedAbove = top < rect.top;
    }
    let left = state.popAlignRight ? (rect.right - popW) : rect.left;
    left = Math.max(8, Math.min(left, window.innerWidth - popW - 8));
    const vOrigin = flippedAbove ? 'bottom' : 'top';
    const hOrigin = state.popAlignRight ? 'right' : 'left';
    pop.style.setProperty('--pop-origin', vOrigin + ' ' + hOrigin);
    pop.style.top = Math.round(top) + 'px';
    pop.style.left = Math.round(left) + 'px';
  }

  function closePop(restoreFocus = false) {
    const pop = $('pop');
    if (pop.hidden) return;
    const prevAnchor = state.popAnchor;
    pop.hidden = true;
    pop.classList.remove('pop-wide');
    pop.innerHTML = '';
    if (prevAnchor) prevAnchor.setAttribute('aria-expanded', 'false');
    state.popKind = null;
    state.popAnchor = null;
    state.popRender = null;
    if (restoreFocus && prevAnchor) prevAnchor.focus();
  }

  function openPop(kind, anchorEl, alignRight, renderFn, wide = false) {
    if (!($('pop').hidden) && state.popKind === kind && state.popAnchor === anchorEl) {
      closePop();
      return;
    }
    closePop();
    const pop = $('pop');
    pop.classList.toggle('pop-wide', Boolean(wide));
    state.popKind = kind;
    state.popAnchor = anchorEl;
    state.popAlignRight = Boolean(alignRight);
    state.popRender = renderFn;
    pop.style.setProperty('--pop-origin', alignRight ? 'top right' : 'top left');
    anchorEl.setAttribute('aria-expanded', 'true');
    renderFn(pop);
    pop.hidden = false;
    positionPop();
  }

  function refreshOpenPop() {
    if (!$('pop').hidden && state.popRender) {
      state.popRender($('pop'));
      positionPop();
    }
  }

  document.addEventListener('mousedown', (e) => {
    const pop = $('pop');
    if (!pop.hidden && !pop.contains(e.target) && !(state.popAnchor && state.popAnchor.contains(e.target))) {
      closePop();
    }
  });

  window.addEventListener('resize', () => closePop());
  $('canvas-wrap').addEventListener('scroll', () => closePop());

  function openWorkspacePop(anchorEl) {
    const trigger = anchorEl || $('btn-set-workspace') || $('btn-add-workspace');
    openPop('workspace', trigger, true, (pop) => {
      const ws = state.workspaces || {
        currentWorkspace: state.overview ? state.overview.workspacePath : '',
        recentWorkspaces: state.overview && state.overview.workspacePath ? [state.overview.workspacePath] : [],
        canPickFolder: Boolean(state.overview && state.overview.canPickFolder)
      };
      const canReveal = Boolean(state.overview && state.overview.canRevealInFinder && ws.currentWorkspace);
      pop.innerHTML = '';

      const cap = document.createElement('div');
      cap.className = 'pop-cap';
      cap.textContent = t('ws.recent');
      pop.appendChild(cap);

      const list = document.createElement('div');
      list.className = 'pop-list';
      (ws.recentWorkspaces || []).forEach((wsPath) => {
        const isCurrent = wsPath === ws.currentWorkspace;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (isCurrent ? ' sel' : '');
        btn.title = wsPath;
        btn.innerHTML =
          '<div class="pop-item-main">' +
            '<div class="pop-item-title">' + escapeHtml(basename(wsPath)) + '</div>' +
            '<div class="pop-item-sub">' + escapeHtml(shortenHomePath(wsPath)) + '</div>' +
          '</div>' +
          (isCurrent ? CHECK_SVG : '');
        btn.addEventListener('click', () => {
          if (isCurrent) {
            closePop();
          } else {
            selectWorkspacePath(wsPath, errBox);
          }
        });
        list.appendChild(btn);
      });
      pop.appendChild(list);

      const sep = document.createElement('div');
      sep.className = 'pop-sep';
      pop.appendChild(sep);

      if (ws.canPickFolder) {
        const pickBtn = document.createElement('button');
        pickBtn.type = 'button';
        pickBtn.className = 'pop-item';
        pickBtn.textContent = t('ws.pick');
        pickBtn.addEventListener('click', () => pickWorkspaceFolder(errBox));
        pop.appendChild(pickBtn);
      }

      if (canReveal) {
        const revBtn = document.createElement('button');
        revBtn.type = 'button';
        revBtn.className = 'pop-item';
        revBtn.textContent = t('ws.reveal');
        revBtn.addEventListener('click', () => {
          closePop();
          revealPath(ws.currentWorkspace);
        });
        pop.appendChild(revBtn);
      }

      const form = document.createElement('form');
      form.className = 'pop-form';
      form.innerHTML =
        '<input type="text" name="workspace-path" class="pop-input" placeholder="' + escapeHtml(t('ws.inputPlaceholder')) + '" spellcheck="false">' +
        '<button type="submit" class="btn-sec">' + escapeHtml(t('ws.open')) + '</button>';
      const inp = form.querySelector('input');
      form.addEventListener('submit', (ev) => {
        ev.preventDefault();
        const val = inp.value.trim();
        if (val) selectWorkspacePath(val, errBox);
      });
      pop.appendChild(form);

      const errBox = document.createElement('div');
      errBox.className = 'pop-err';
      errBox.hidden = true;
      pop.appendChild(errBox);
    }, true);
    loadWorkspaces();
  }

  function shortImageRef(ref) {
    const s = String(ref || '').trim();
    return s.startsWith('docker.io/library/') ? s.slice('docker.io/library/'.length) : s;
  }

  function sameImageRef(a, b) {
    if (!a || !b) return false;
    const sa = shortImageRef(a);
    const sb = shortImageRef(b);
    return a === b || sa === sb || (!sa.includes(':') && sa + ':latest' === sb) || (!sb.includes(':') && sb + ':latest' === sa);
  }

  function openImagePop() {
    openPop('base-image', $('btn-image-pick'), false, (pop) => {
      pop.innerHTML = '';
      const curRaw = String(getDraftAgent().image || '').trim();
      const isOfficial = !curRaw || sameImageRef(curRaw, DEFAULT_BASE_IMAGE);
      const cachedList = (state.images || []).filter((item) =>
        item &&
        item.reference &&
        !sameImageRef(item.reference, DEFAULT_BASE_IMAGE) &&
        !item.reference.startsWith('ghcr.io/apple/containerization/vminit')
      );
      const inCached = !isOfficial && cachedList.some((item) => sameImageRef(item.reference, curRaw));

      const applyImageSelection = async (nextImage, fromCustomInput = false) => {
        closePop();
        const cleaned = String(nextImage || '').trim();
        if (fromCustomInput) {
          getDraftAgent().image = cleaned || null;
        } else {
          getDraftAgent().image = (!cleaned || cleaned === DEFAULT_BASE_IMAGE) ? null : cleaned;
        }
        syncUI();
        await commitProject({ rowEl: $('btn-image-pick'), force: !state.projectExists });
      };

      const topList = document.createElement('div');
      topList.className = 'pop-list';

      const officialBtn = document.createElement('button');
      officialBtn.type = 'button';
      officialBtn.className = 'pop-item' + (isOfficial ? ' sel' : '');
      officialBtn.innerHTML =
        '<div class="pop-item-main">' +
          '<div class="pop-title-row">' +
            '<span class="pop-item-title" style="font-weight:500">' + escapeHtml(t('home.imageOfficialTitle')) + '</span>' +
            '<span class="pop-badge">' + escapeHtml(t('home.recommendedBadge')) + '</span>' +
          '</div>' +
          '<div class="pop-item-desc">' + escapeHtml(t('home.imageOfficialDesc')) + '</div>' +
        '</div>' +
        (isOfficial ? CHECK_SVG : '');
      officialBtn.addEventListener('click', () => applyImageSelection(null));
      topList.appendChild(officialBtn);

      if (!isOfficial && !inCached) {
        const activeCustomBtn = document.createElement('button');
        activeCustomBtn.type = 'button';
        activeCustomBtn.className = 'pop-item sel';
        activeCustomBtn.title = curRaw;
        activeCustomBtn.innerHTML =
          '<div class="pop-item-main">' +
            '<div class="pop-item-title" style="font-family:var(--code);font-size:12px">' + escapeHtml(curRaw) + '</div>' +
          '</div>' +
          CHECK_SVG;
        activeCustomBtn.addEventListener('click', () => closePop());
        topList.appendChild(activeCustomBtn);
      }

      pop.appendChild(topList);

      if (cachedList.length > 0) {
        const cap = document.createElement('div');
        cap.className = 'pop-cap';
        cap.textContent = t('home.imageCachedCap');
        pop.appendChild(cap);

        const cachedContainer = document.createElement('div');
        cachedContainer.className = 'pop-list';
        cachedList.forEach((img) => {
          const isSel = !isOfficial && sameImageRef(curRaw, img.reference);
          const displayRef = shortImageRef(img.reference);
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = 'pop-item' + (isSel ? ' sel' : '');
          btn.title = img.reference;
          btn.innerHTML =
            '<div class="pop-item-main">' +
              '<div class="pop-item-title" style="font-family:var(--code);font-size:12px">' + escapeHtml(displayRef) + '</div>' +
            '</div>' +
            '<div class="row-actions">' +
              (img.sizeFormatted ? '<span class="pop-item-sub">' + escapeHtml(img.sizeFormatted) + '</span>' : '') +
              (isSel ? CHECK_SVG : '') +
            '</div>';
          btn.addEventListener('click', () => applyImageSelection(displayRef));
          cachedContainer.appendChild(btn);
        });
        pop.appendChild(cachedContainer);
      }

      const sep = document.createElement('div');
      sep.className = 'pop-sep';
      pop.appendChild(sep);

      const form = document.createElement('form');
      form.className = 'pop-form';
      form.innerHTML =
        '<input type="text" name="custom-image" class="pop-input" placeholder="' + escapeHtml(t('home.imageInputPlaceholder')) + '" spellcheck="false">' +
        '<button type="submit" class="btn-sec">' + escapeHtml(t('home.imageUse')) + '</button>';
      const inp = form.querySelector('input');
      if (!isOfficial) {
        inp.value = curRaw;
      }
      form.addEventListener('submit', (ev) => {
        ev.preventDefault();
        applyImageSelection(inp.value, true);
      });
      pop.appendChild(form);
    }, true);
  }

  function openEnvComboPop() {
    openPop('env-combo', $('btn-env-combo'), true, (pop) => {
      pop.innerHTML = '';
      const layers = getEnvLayers();
      const comboKind = getEnvComboKind(layers);
      const list = document.createElement('div');
      list.className = 'pop-list';

      const presets = [
        {
          kind: 'standard',
          layers: [],
          title: t('home.envStandardTitle'),
          desc: t('home.envStandardDesc'),
          recommended: true
        },
        {
          kind: 'node24',
          layers: ['node24'],
          title: t('home.envNodeTitle'),
          desc: t('home.envNodeDesc'),
          recommended: false
        }
      ];

      presets.forEach((item) => {
        const isSel = comboKind === item.kind;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (isSel ? ' sel' : '');
        btn.innerHTML =
          '<div class="pop-item-main">' +
            '<div class="pop-title-row">' +
              '<span class="pop-item-title" style="font-weight:500">' + escapeHtml(item.title) + '</span>' +
              (item.recommended ? '<span class="pop-badge">' + escapeHtml(t('home.recommendedBadge')) + '</span>' : '') +
            '</div>' +
            '<div class="pop-item-desc">' + escapeHtml(item.desc) + '</div>' +
          '</div>' +
          (isSel ? CHECK_SVG : '');
        btn.addEventListener('click', async () => {
          closePop();
          applyConfigurations(item.layers, getPrimaryAgent());
          syncUI();
          await commitProject({ rowEl: $('btn-env-combo'), force: !state.projectExists });
        });
        list.appendChild(btn);
      });

      if (comboKind === 'custom') {
        const customBtn = document.createElement('button');
        customBtn.type = 'button';
        customBtn.className = 'pop-item sel';
        customBtn.innerHTML =
          '<div class="pop-item-main">' +
            '<div class="pop-item-title">' + escapeHtml(t('home.envCustomTitle', { layers: layers.join(', ') })) + '</div>' +
          '</div>' +
          CHECK_SVG;
        customBtn.addEventListener('click', () => closePop());
        list.appendChild(customBtn);
      }

      pop.appendChild(list);

      const sep = document.createElement('div');
      sep.className = 'pop-sep';
      pop.appendChild(sep);

      const customSetBtn = document.createElement('button');
      customSetBtn.type = 'button';
      customSetBtn.className = 'pop-item';
      customSetBtn.innerHTML =
        '<span class="pop-item-title" style="color:var(--fg-2)">' + escapeHtml(t('home.envCustomSettings')) + '</span>';
      customSetBtn.addEventListener('click', () => {
        closePop();
        $('set-search').value = '';
        setView('settings');
        setTab('advanced');
        const rawInput = $('f-raw-configs');
        if (rawInput) {
          rawInput.focus();
          rawInput.select();
        }
      });
      pop.appendChild(customSetBtn);
    }, true);
  }

  function openTerminalPop() {
    openPop('terminal', $('btn-terminal-pick'), true, (pop) => {
      pop.innerHTML = '';
      const list = document.createElement('div');
      list.className = 'pop-list';
      const options = (state.terminals || []).filter((item) => item && item.installed !== false);

      options.forEach((item) => {
        const isSel = item.id === state.selectedTerminal;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (isSel ? ' sel' : '');
        btn.innerHTML =
          '<div class="pop-title-row">' +
            '<span class="pop-item-title">' + escapeHtml(terminalDisplayName(item.id)) + '</span>' +
            (item.recommended ? '<span class="pop-badge">' + escapeHtml(t('home.recommendedBadge')) + '</span>' : '') +
          '</div>' +
          (isSel ? CHECK_SVG : '');
        btn.addEventListener('click', async () => {
          closePop();
          if (item.id === state.selectedTerminal) return;
          try {
            const d = await api('/api/terminals/select', {
              method: 'POST',
              body: JSON.stringify({ id: item.id })
            });
            if (Array.isArray(d.terminals) && d.terminals.length) state.terminals = d.terminals;
            state.selectedTerminal = d.selectedTerminal || item.id;
            if (state.overview) {
              state.overview.terminals = state.terminals;
              state.overview.selectedTerminal = state.selectedTerminal;
            }
            syncUI();
            pulseFlash($('btn-terminal-pick'));
          } catch (err) {
            setStatus(err.message, true);
          }
        });
        list.appendChild(btn);
      });

      pop.appendChild(list);
    });
  }

  function openComputePop() {
    openPop('compute', $('btn-compute'), false, (pop) => {
      pop.innerHTML = '';
      const a = getDraftAgent();
      const curCpus = a.cpus || 1;
      const curMem = a.memoryMiB || 1536;
      const list = document.createElement('div');
      list.className = 'pop-list';

      COMPUTE_TIERS.forEach((tier) => {
        const isSel = curCpus === tier.cpus && curMem === tier.mem;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (isSel ? ' sel' : '');
        btn.innerHTML =
          '<span class="pop-item-title">' + escapeHtml(t(tier.labelKey)) + '</span>' +
          (isSel ? CHECK_SVG : '');
        btn.addEventListener('click', async () => {
          closePop();
          const ag = getDraftAgent();
          if (tier.cpus === 1 && tier.mem === 1536 && !getSavedAgent().cpus && !getSavedAgent().memoryMiB && !state.projectExists) {
            ag.cpus = null;
            ag.memoryMiB = null;
          } else {
            ag.cpus = tier.cpus;
            ag.memoryMiB = tier.mem;
          }
          syncUI();
          await commitProject({ rowEl: $('btn-compute'), force: !state.projectExists });
        });
        list.appendChild(btn);
      });
      pop.appendChild(list);
    });
  }

  function openProfilePop() {
    openPop('profile', $('btn-profile-pick'), true, (pop) => {
      pop.innerHTML = '';
      const current = getDraftAgent().profile || 'default';
      const names = ['default'];
      (state.availableProfiles || []).forEach((p) => {
        if (p && !p.startsWith('__TEST_') && !names.includes(p)) names.push(p);
      });
      if (current && !names.includes(current)) names.push(current);

      const cap = document.createElement('div');
      cap.className = 'pop-cap';
      cap.textContent = t('home.profiles');
      pop.appendChild(cap);

      const list = document.createElement('div');
      list.className = 'pop-list';
      names.forEach((name) => {
        const isSel = name === current;
        const label = name === 'default' ? t('home.defaultChip') : name;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (isSel ? ' sel' : '');
        btn.title = name;
        btn.innerHTML =
          '<span class="pop-item-title">' + escapeHtml(label) + '</span>' +
          (isSel ? CHECK_SVG : '');
        btn.addEventListener('click', async () => {
          closePop();
          if (isSel && state.projectExists) return;
          getDraftAgent().profile = name === 'default' ? null : name;
          syncUI();
          await commitProject({ rowEl: $('btn-profile-pick'), force: !state.projectExists });
        });
        list.appendChild(btn);
      });
      pop.appendChild(list);

      const sep = document.createElement('div');
      sep.className = 'pop-sep';
      pop.appendChild(sep);

      const form = document.createElement('form');
      form.className = 'pop-form';
      form.innerHTML =
        '<input type="text" name="new-profile" class="pop-input" placeholder="' + escapeHtml(t('home.newProfilePlaceholder')) + '" spellcheck="false">' +
        '<button type="submit" class="btn-sec">' + escapeHtml(t('home.newProfile')) + '</button>';
      const inp = form.querySelector('input');
      const subBtn = form.querySelector('button');
      const errBox = document.createElement('div');
      errBox.className = 'pop-err';
      errBox.hidden = true;

      form.addEventListener('submit', async (ev) => {
        ev.preventDefault();
        const rawName = inp.value.trim();
        if (!rawName) return;
        errBox.hidden = true;
        inp.disabled = true;
        subBtn.disabled = true;
        try {
          const updated = await api('/api/profiles', {
            method: 'POST',
            body: JSON.stringify({ name: rawName })
          });
          state.profiles = updated.profiles || [];
          state.availableProfiles = state.profiles.map((p) => p.name);
          closePop();
          getDraftAgent().profile = rawName === 'default' ? null : rawName;
          syncUI();
          renderDataTab();
          await commitProject({ rowEl: $('btn-profile-pick'), silent: true, force: true });
          pulseFlash($('btn-profile-pick'));
          setStatus(t('status.profileCreated', { name: rawName }));
        } catch (err) {
          errBox.textContent = err.message;
          errBox.hidden = false;
          positionPop();
          inp.disabled = false;
          subBtn.disabled = false;
          inp.focus();
        }
      });

      pop.appendChild(form);
      pop.appendChild(errBox);
    });
  }

  function openMountSchemePop() {
    openPop('mount-scheme', $('btn-mount-scheme'), true, (pop) => {
      pop.innerHTML = '';
      const cur = getDraftAgent().mountPathScheme || '';
      const opts = [
        { val: '', label: t('set.mountScheme.default') },
        { val: 'workspace', label: t('set.mountScheme.workspace') },
        { val: 'host', label: t('set.mountScheme.host') }
      ];
      const list = document.createElement('div');
      list.className = 'pop-list';
      opts.forEach((opt) => {
        const isSel = cur === opt.val;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (isSel ? ' sel' : '');
        btn.innerHTML =
          '<span class="pop-item-title">' + escapeHtml(opt.label) + '</span>' +
          (isSel ? CHECK_SVG : '');
        btn.addEventListener('click', async () => {
          closePop();
          getDraftAgent().mountPathScheme = opt.val || null;
          syncUI();
          await commitProject({ rowEl: $('row-mount-scheme'), statusKey: 'status.savedNext' });
        });
        list.appendChild(btn);
      });
      pop.appendChild(list);
    });
  }

  function setView(view) {
    state.activeView = (view === 'settings' || view === 'monitor') ? view : 'agents';
    const inSettings = state.activeView === 'settings';
    const inMonitor = state.activeView === 'monitor';
    $('view-agents').hidden = inSettings || inMonitor;
    $('view-settings').hidden = !inSettings;
    $('view-monitor').hidden = !inMonitor;
    $('canvas-wrap').classList.toggle('is-settings', inSettings || inMonitor);
    $('btn-back').hidden = !(inSettings || inMonitor);
    const settingsBtn = $('btn-settings');
    settingsBtn.classList.toggle('active', inSettings);
    settingsBtn.setAttribute('aria-pressed', inSettings ? 'true' : 'false');
    const monitorBtn = $('btn-monitor');
    monitorBtn.classList.toggle('active', inMonitor);
    monitorBtn.setAttribute('aria-pressed', inMonitor ? 'true' : 'false');

    if (state.monitorTimer) {
      clearInterval(state.monitorTimer);
      state.monitorTimer = null;
    }

    if (!inSettings) {
      state.activeHintRow = null;
      renderFooterHint();
    } else {
      updateSettingsFilter();
      if (state.activeTab === 'data') {
        loadProfiles();
        loadImages();
      }
    }

    if (inMonitor) {
      loadMonitor();
      state.monitorTimer = setInterval(() => {
        if (state.activeView === 'monitor') loadMonitor();
      }, 5000);
    }
  }

  function formatCompactNumber(n) {
    const val = Number(n) || 0;
    if (val >= 1000000) return (val / 1000000).toFixed(val >= 10000000 ? 1 : 2).replace(/\.0+$/, '') + 'M';
    if (val >= 1000) return (val / 1000).toFixed(val >= 10000 ? 0 : 1).replace(/\.0$/, '') + 'K';
    return String(val);
  }

  function formatDurationShort(sec) {
    const s = Math.max(0, Number(sec) || 0);
    if (s < 60) return s + 's';
    const m = Math.floor(s / 60);
    if (m < 60) return m + 'm ' + (s % 60) + 's';
    const h = Math.floor(m / 60);
    return h + 'h ' + (m % 60) + 'm';
  }

  function formatRelTime(isoStr) {
    if (!isoStr) return '';
    const d = new Date(isoStr);
    if (isNaN(d.getTime())) return '';
    const diff = Math.max(0, Math.floor((Date.now() - d.getTime()) / 1000));
    if (diff < 60) return diff + 's';
    if (diff < 3600) return Math.floor(diff / 60) + 'm';
    if (diff < 86400) return Math.floor(diff / 3600) + 'h';
    return Math.floor(diff / 86400) + 'd';
  }

  async function loadMonitor() {
    try {
      const qs = new URLSearchParams();
      qs.set('window', state.monitorWindow || '24h');
      if (state.monitorWorkspace) qs.set('workspace', state.monitorWorkspace);
      state.monitorData = await api('/api/monitor?' + qs.toString());
      renderMonitor();
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  function openMonitorWsPop() {
    openPop('mon-ws', $('btn-mon-ws'), false, (pop) => {
      pop.innerHTML = '';
      const list = document.createElement('div');
      list.className = 'pop-list';

      const allBtn = document.createElement('button');
      allBtn.type = 'button';
      allBtn.className = 'pop-item' + (!state.monitorWorkspace ? ' sel' : '');
      allBtn.innerHTML =
        '<div class="pop-title-row"><span class="pop-item-title">' + escapeHtml(t('mon.allWorkspaces')) + '</span>' +
        (!state.monitorWorkspace ? CHECK_SVG : '') + '</div>';
      allBtn.addEventListener('click', () => {
        state.monitorWorkspace = '';
        closePop();
        loadMonitor();
      });
      list.appendChild(allBtn);

      getWorkspaceListItems().forEach((ws) => {
        const active = state.monitorWorkspace === ws.path;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (active ? ' sel' : '');
        btn.innerHTML =
          '<div class="pop-title-row"><span class="pop-item-title">' + escapeHtml(ws.name || basename(ws.path)) + '</span>' +
          (active ? CHECK_SVG : '') + '</div>';
        btn.addEventListener('click', () => {
          state.monitorWorkspace = ws.path;
          closePop();
          loadMonitor();
        });
        list.appendChild(btn);
      });

      pop.appendChild(list);
    });
  }

  function formatAbsTime(iso) {
    if (!iso) return '-';
    const d = new Date(iso);
    if (isNaN(d.getTime())) return iso;
    const pad = (n) => String(n).padStart(2, '0');
    return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
      ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
  }

  async function clearMonitorLogs() {
    const btn = $('btn-mon-clear');
    if (btn) btn.disabled = true;
    try {
      state.monitorExpandedKey = null;
      state.monitorData = await api('/api/monitor/clear', { method: 'POST' });
      renderMonitor();
      setStatus(t('mon.cleared'));
    } catch (err) {
      setStatus(err.message, true);
    } finally {
      if (btn) btn.disabled = false;
    }
  }

  async function openMonitorLogsDir() {
    const dir = state.monitorData && state.monitorData.telemetryDir;
    if (!dir) return;
    try {
      await api('/api/reveal', {
        method: 'POST',
        body: JSON.stringify({ path: dir })
      });
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  function buildMonitorExpandableCard(items, emptyKey) {
    const card = document.createElement('div');
    card.className = 'list';
    if (!items.length) {
      card.innerHTML = '<div class="empty-row">' + escapeHtml(t(emptyKey)) + '</div>';
      return card;
    }
    items.forEach((it) => {
      const wrap = document.createElement('div');
      wrap.className = 'mon-item';
      const row = document.createElement('div');
      row.className = 'mon-row is-clickable';
      row.innerHTML = it.rowHtml;
      row.addEventListener('click', () => {
        state.monitorExpandedKey = (state.monitorExpandedKey === it.key) ? null : it.key;
        renderMonitor();
      });
      wrap.appendChild(row);

      if (state.monitorExpandedKey === it.key) {
        const det = document.createElement('div');
        det.className = 'mon-detail';
        const head = document.createElement('div');
        head.className = 'mon-detail-head';
        const headTitle = document.createElement('span');
        headTitle.textContent = t('mon.debugTitle');
        const copyBtn = document.createElement('button');
        copyBtn.type = 'button';
        copyBtn.className = 'btn-sec btn-sec-xs';
        copyBtn.textContent = t('mon.copyDetail');
        copyBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          const txt = typeof it.copyText === 'string' ? it.copyText : JSON.stringify(it.copyText, null, 2);
          copyText(txt, 'mon.copied');
        });
        head.append(headTitle, copyBtn);

        const grid = document.createElement('div');
        grid.className = 'mon-detail-grid';
        (it.fields || []).forEach(([k, v]) => {
          if (v === null || v === undefined || v === '') return;
          const kEl = document.createElement('div');
          kEl.className = 'mon-detail-k';
          kEl.textContent = k;
          const vEl = document.createElement('div');
          vEl.className = 'mon-detail-v';
          vEl.textContent = String(v);
          grid.append(kEl, vEl);
        });
        det.append(head, grid);
        wrap.appendChild(det);
      }
      card.appendChild(wrap);
    });
    return card;
  }

  function renderMonitor() {
    const wsLabel = state.monitorWorkspace ? basename(state.monitorWorkspace) : t('mon.allWorkspaces');
    $('lbl-mon-ws').textContent = wsLabel;
    document.querySelectorAll('#mon-windows .seg-btn').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.win === state.monitorWindow);
    });
    document.querySelectorAll('#mon-tabs .set-nav-btn').forEach((btn) => {
      const active = btn.dataset.mtab === state.monitorTab;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-selected', active ? 'true' : 'false');
    });

    const tabTitleMap = {
      overview: 'mon.tabOverview',
      network: 'mon.tabNetwork',
      errors: 'mon.tabErrors',
      events: 'mon.tabEvents'
    };
    const winLabelMap = { '24h': 'mon.win24h', '7d': 'mon.win7d', all: 'mon.winAll' };
    const mTitle = $('mon-page-title');
    if (mTitle) mTitle.textContent = t(tabTitleMap[state.monitorTab] || 'mon.tabOverview');
    const mScope = $('mon-page-scope');
    if (mScope) mScope.textContent = wsLabel + ' · ' + t(winLabelMap[state.monitorWindow] || 'mon.win24h');
    const mDesc = $('mon-page-desc');
    if (mDesc) mDesc.textContent = t('mon.desc.' + (state.monitorTab || 'overview'));
    const kpiWrap = $('mon-kpis-wrap');
    if (kpiWrap) kpiWrap.hidden = state.monitorTab !== 'overview';

    const d = state.monitorData;
    const body = $('mon-body');
    if (!d) {
      body.innerHTML = '';
      return;
    }

    const tot = d.totals || {};
    $('mon-live-dot').hidden = !(tot.runningSessions > 0);
    const navLive = $('mon-nav-live-dot');
    if (navLive) navLive.hidden = !(tot.runningSessions > 0);

    const cntNet = $('mon-cnt-net');
    if (cntNet) {
      const n = (d.domains || []).length;
      cntNet.textContent = String(n);
      cntNet.hidden = n === 0;
    }
    const cntErr = $('mon-cnt-err');
    if (cntErr) {
      const n = tot.errorCount || 0;
      cntErr.textContent = String(n);
      cntErr.hidden = n === 0;
    }
    const cntEvt = $('mon-cnt-evt');
    if (cntEvt) {
      const n = (d.events || []).length;
      cntEvt.textContent = String(n);
      cntEvt.hidden = n === 0;
    }
    const vmVal = $('mon-kpi-vm');
    vmVal.textContent = String(tot.runningSessions || 0);
    vmVal.className = 'mon-kpi-val' + (tot.runningSessions > 0 ? ' is-ok' : '');
    $('mon-kpi-vm-sub').textContent = t('mon.sessionsFmt', { count: tot.totalSessions || 0 });

    $('mon-kpi-tokens').textContent = formatCompactNumber(tot.totalTokens || 0);
    $('mon-kpi-cost').textContent = '$' + Number(tot.estimatedCostUSD || 0).toFixed(2);

    $('mon-kpi-skillmcp').textContent = String((tot.skillCalls || 0) + (tot.mcpCalls || 0));
    $('mon-kpi-tools-sub').textContent = t('mon.toolsFmt', { count: tot.toolCalls || 0 });

    const errVal = $('mon-kpi-err');
    errVal.textContent = String(tot.errorCount || 0);
    errVal.className = 'mon-kpi-val' + ((tot.errorCount || 0) > 0 ? ' is-err' : '');
    $('mon-kpi-net-sub').textContent = t('mon.netFmt', { count: tot.networkRequests || 0 });

    body.innerHTML = '';

    const addSection = (titleKey, card) => {
      const h = document.createElement('div');
      h.className = 'mon-sec-title';
      h.textContent = t(titleKey);
      body.append(h, card);
    };

    const mapMcpItems = (arr, prefix) => arr.map((m, idx) => ({
      key: prefix + ':' + m.name + ':' + idx,
      rowHtml:
        '<div class="mon-row-main">' +
          '<div class="mon-row-top">' +
            '<span class="mon-row-title is-mono">' + escapeHtml(m.name) + '</span>' +
            (m.errorCount > 0 ? '<span class="mon-badge is-red">' + m.errorCount + ' err</span>' : '') +
          '</div>' +
          (m.subtitle ? '<div class="mon-row-sub">' + escapeHtml(m.subtitle) + '</div>' : '') +
        '</div>' +
        '<div class="mon-row-right">' +
          '<span class="mon-badge">' + m.count + '×</span>' +
          '<span class="mon-time">' + escapeHtml(formatRelTime(m.lastUsedAt)) + '</span>' +
        '</div>',
      fields: [
        ['Name', m.name],
        ['Calls', m.count + (m.errorCount > 0 ? ' (' + m.errorCount + ' errors)' : '')],
        ['Source', m.subtitle || '-'],
        ['Last seen', formatAbsTime(m.lastUsedAt)]
      ],
      copyText: m
    }));

    if (state.monitorTab === 'overview') {
      const sessItems = (d.sessions || []).slice(0, 15).map((s) => {
        const badgeCls = s.status === 'running' ? 'is-green' : (s.status === 'error' ? 'is-red' : '');
        const badgeTxt = s.status === 'running' ? t('mon.running') : (s.status === 'error' ? t('mon.failed') : t('mon.exited'));
        return {
          key: 'sess:' + s.sessionId,
          rowHtml:
            '<div class="mon-row-main">' +
              '<div class="mon-row-top">' +
                '<span class="mon-row-title">' + escapeHtml(s.workspaceName + ' · ' + s.primaryAgent) + '</span>' +
                '<span class="mon-badge ' + badgeCls + '">' + escapeHtml(badgeTxt) + '</span>' +
              '</div>' +
              '<div class="mon-row-sub">' + escapeHtml((s.errorMessage || s.image || '') + (s.runtime ? ' · ' + s.runtime : '')) + '</div>' +
            '</div>' +
            '<div class="mon-row-right">' +
              '<span class="mon-time">' + escapeHtml(formatDurationShort(s.durationSeconds)) + '</span>' +
            '</div>',
          fields: [
            ['Session', s.sessionId],
            ['Workspace', s.workspacePath],
            ['Agent', s.primaryAgent + ' (' + s.mode + ')'],
            ['Profile', s.profile],
            ['Image', s.image],
            ['Runtime', s.runtime],
            ['Started', formatAbsTime(s.startedAt)],
            ['Ended', s.endedAt ? formatAbsTime(s.endedAt) : 'running'],
            ['Exit code', s.exitCode != null ? String(s.exitCode) : '-'],
            ['Error', s.errorMessage || '']
          ],
          copyText: s
        };
      });
      addSection('mon.secSessions', buildMonitorExpandableCard(sessItems, 'mon.emptySessions'));

      const skillItems = (d.skills || []).slice(0, 15).map((sk, idx) => ({
        key: 'skill:' + sk.name + ':' + idx,
        rowHtml:
          '<div class="mon-row-main">' +
            '<div class="mon-row-top">' +
              '<span class="mon-row-title is-mono">' + escapeHtml(sk.name) + '</span>' +
              (sk.subtitle ? '<span class="mon-badge">' + escapeHtml(sk.subtitle) + '</span>' : '') +
            '</div>' +
          '</div>' +
          '<div class="mon-row-right">' +
            '<span class="mon-badge is-accent">' + sk.count + '×</span>' +
            '<span class="mon-time">' + escapeHtml(formatRelTime(sk.lastUsedAt)) + '</span>' +
          '</div>',
        fields: [
          ['Skill', sk.name],
          ['Count', String(sk.count)],
          ['Agent', sk.subtitle || '-'],
          ['Last used', formatAbsTime(sk.lastUsedAt)]
        ],
        copyText: sk
      }));
      addSection('mon.secSkills', buildMonitorExpandableCard(skillItems, 'mon.emptySkills'));

      addSection('mon.secMcp', buildMonitorExpandableCard(mapMcpItems((d.mcpTools || []).slice(0, 15), 'ov-mcp'), 'mon.emptyMcp'));
      return;
    }

    if (state.monitorTab === 'network') {
      const domItems = (d.domains || []).slice(0, 40).map((dom, idx) => {
        const routeText = dom.route ? ('→ ' + dom.route) : '';
        const target = dom.host + (dom.port && dom.port !== 53 ? ':' + dom.port : '');
        const recentHits = (d.events || [])
          .filter((ev) => (ev.kind === 'network' || ev.kind === 'dns') && (ev.title === dom.host || ev.title === target))
          .slice(0, 6)
          .map((ev) => formatAbsTime(ev.timestamp) + ' · ' + (ev.ok ? 'OK' : 'ERR') + (ev.detail ? ' · ' + ev.detail : ''))
          .join('\n');
        return {
          key: 'dom:' + dom.kind + ':' + target + ':' + idx,
          rowHtml:
            '<div class="mon-row-main">' +
              '<div class="mon-row-top">' +
                '<span class="mon-row-title is-mono">' + escapeHtml(target) + '</span>' +
                '<span class="mon-badge">' + escapeHtml((dom.kind || 'net').toUpperCase()) + '</span>' +
                (dom.errorCount > 0 ? '<span class="mon-badge is-red">' + dom.errorCount + ' err</span>' : '') +
              '</div>' +
              (routeText ? '<div class="mon-row-sub" style="font-family:var(--code)">' + escapeHtml(routeText) + '</div>' : '') +
            '</div>' +
            '<div class="mon-row-right">' +
              '<span class="mon-badge">' + dom.count + '×</span>' +
              '<span class="mon-time">' + escapeHtml(formatRelTime(dom.lastSeenAt)) + '</span>' +
            '</div>',
          fields: [
            ['Target', target],
            ['Type', (dom.kind || 'network').toUpperCase()],
            ['Route', dom.route || 'direct / unknown'],
            ['Hits', dom.count + (dom.errorCount > 0 ? ' (' + dom.errorCount + ' errors)' : '')],
            ['Last seen', formatAbsTime(dom.lastSeenAt)],
            ['Recent', recentHits]
          ],
          copyText: dom
        };
      });
      addSection('mon.secDomains', buildMonitorExpandableCard(domItems, 'mon.emptyDomains'));
      addSection('mon.secMcp', buildMonitorExpandableCard(mapMcpItems((d.mcpTools || []).slice(0, 30), 'net-mcp'), 'mon.emptyMcp'));
      return;
    }

    if (state.monitorTab === 'errors') {
      const errItems = (d.errors || []).map((e, idx) => ({
        key: 'err:' + e.timestamp + ':' + idx,
        rowHtml:
          '<div class="mon-row-main">' +
            '<div class="mon-row-top">' +
              '<span class="mon-badge is-red">' + escapeHtml(e.source) + '</span>' +
              '<span class="mon-row-title">' + escapeHtml(e.title) + '</span>' +
            '</div>' +
            '<div class="mon-row-sub" title="' + escapeHtml(e.detail || '') + '">' +
              escapeHtml((e.workspace ? '[' + e.workspace + '] ' : '') + (e.detail || '')) +
            '</div>' +
          '</div>' +
          '<div class="mon-row-right">' +
            '<span class="mon-time">' + escapeHtml(formatRelTime(e.timestamp)) + '</span>' +
          '</div>',
        fields: [
          ['Time', formatAbsTime(e.timestamp)],
          ['Source', e.source],
          ['Workspace', e.workspace || '-'],
          ['Title', e.title],
          ['Detail', e.detail || '-']
        ],
        copyText: e
      }));
      body.appendChild(buildMonitorExpandableCard(errItems, 'mon.emptyErrors'));
      return;
    }

    const filterKinds = [
      ['all', 'mon.filterAll'],
      ['network', 'mon.filterNetwork'],
      ['dns', 'mon.filterDns'],
      ['mcp', 'mon.filterMcp'],
      ['skill', 'mon.filterSkill'],
      ['error', 'mon.filterError'],
      ['session', 'mon.filterSession']
    ];
    const activeKind = state.monitorEventKind || 'all';
    const fbar = document.createElement('div');
    fbar.className = 'mon-filter-bar';
    filterKinds.forEach(([k, labelKey]) => {
      const p = document.createElement('button');
      p.type = 'button';
      p.className = 'mon-pill' + (activeKind === k ? ' active' : '');
      p.textContent = t(labelKey);
      p.addEventListener('click', () => {
        state.monitorEventKind = k;
        renderMonitor();
      });
      fbar.appendChild(p);
    });
    body.appendChild(fbar);

    const filteredEvents = (d.events || []).filter((ev) => activeKind === 'all' || ev.kind === activeKind);
    const evtItems = filteredEvents.map((ev, idx) => {
      const badgeCls = !ev.ok ? 'is-red' : (ev.kind === 'skill' ? 'is-accent' : (ev.kind === 'session' ? 'is-green' : ''));
      return {
        key: 'evt:' + ev.timestamp + ':' + ev.kind + ':' + idx,
        rowHtml:
          '<div class="mon-row-main">' +
            '<div class="mon-row-top">' +
              '<span class="mon-badge ' + badgeCls + '">' + escapeHtml(ev.kind) + '</span>' +
              '<span class="mon-row-title is-mono">' + escapeHtml(ev.title) + '</span>' +
            '</div>' +
            (ev.detail || ev.workspace
              ? '<div class="mon-row-sub">' + escapeHtml((ev.workspace ? '[' + ev.workspace + '] ' : '') + (ev.detail || '')) + '</div>'
              : '') +
          '</div>' +
          '<div class="mon-row-right">' +
            '<span class="mon-time">' + escapeHtml(formatRelTime(ev.timestamp)) + '</span>' +
          '</div>',
        fields: [
          ['Time', formatAbsTime(ev.timestamp)],
          ['Kind', ev.kind + (ev.ok ? ' (ok)' : ' (error)')],
          ['Workspace', ev.workspace || '-'],
          ['Title', ev.title],
          ['Detail', ev.detail || '-']
        ],
        copyText: ev
      };
    });
    body.appendChild(buildMonitorExpandableCard(evtItems, 'mon.emptyEvents'));
  }

  function setTab(tab) {
    state.activeTab = tab;
    document.querySelectorAll('#set-tabs .set-nav-btn').forEach((btn) => {
      const active = btn.dataset.tab === tab;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-selected', active ? 'true' : 'false');
    });
    updateSettingsFilter();
    if (tab === 'data') {
      loadProfiles();
      loadConfigs();
      loadImages();
    }
  }

  function updateSettingsFilter() {
    const query = $('set-search').value.trim().toLowerCase();
    const searching = query.length > 0;
    const isGlobalTab = !searching && (state.activeTab === 'data' || state.activeTab === 'proxy');

    const titleEl = $('set-page-title');
    const scopeEl = $('set-page-scope');
    const descEl = $('set-page-desc');
    const wsName = $('set-ws-name') ? $('set-ws-name').textContent : 'workspace';
    if (searching) {
      titleEl.textContent = t('set.searchPlaceholder') + ' · "' + $('set-search').value.trim() + '"';
      scopeEl.textContent = t('set.globalTitle') + ' + ' + wsName;
      scopeEl.classList.remove('is-global');
      descEl.textContent = t('set.pageDesc.search');
    } else {
      titleEl.textContent = t('set.tab.' + state.activeTab);
      if (isGlobalTab) {
        scopeEl.textContent = t('set.globalTitle');
        scopeEl.classList.add('is-global');
        descEl.textContent = state.activeTab === 'proxy' ? t('set.globalProxyDesc') : t('set.globalDesc');
      } else {
        scopeEl.textContent = wsName;
        scopeEl.classList.remove('is-global');
        descEl.textContent = t('set.pageDesc.' + state.activeTab);
      }
    }

    if (!searching && state.activeTab === 'data') {
      $('set-list').hidden = true;
      $('panel-data').hidden = false;
      $('panel-json').hidden = true;
      return;
    }
    if (!searching && state.activeTab === 'json') {
      $('set-list').hidden = true;
      $('panel-data').hidden = true;
      $('panel-json').hidden = false;
      return;
    }

    $('set-list').hidden = false;
    $('panel-data').hidden = true;
    $('panel-json').hidden = true;

    const expertBtn = $('btn-toggle-expert');
    if (expertBtn) {
      expertBtn.setAttribute('aria-expanded', state.showExpertSettings ? 'true' : 'false');
    }

    let totalVisible = 0;
    const activeProxyMode = getEffectiveProxyMode();
    const groups = document.querySelectorAll('#set-list > .set-group');
    groups.forEach((group) => {
      if (group.id === 'group-expert-toggle') {
        group.hidden = searching || state.activeTab !== 'advanced';
        return;
      }
      const rows = group.querySelectorAll('.set-row, .env-list-wrap');
      let groupVisible = 0;
      let firstRowAssigned = false;
      rows.forEach((row) => {
        let match = false;
        if (searching) {
          const hay = [
            row.textContent || '',
            row.dataset.keywords || ''
          ].join(' ').toLowerCase();
          match = hay.includes(query);
        } else {
          match = row.dataset.tab === state.activeTab;
          if (match && row.dataset.proxyGroup) {
            match = row.dataset.proxyGroup === activeProxyMode;
          }
          if (match && row.dataset.expert === '1' && !state.showExpertSettings) {
            match = false;
          }
        }
        if (row.id === 'env-rows' && searching) {
          const envHead = $('row-env-head');
          if (envHead && !envHead.hidden) match = true;
        }
        row.hidden = !match;
        row.classList.remove('first-visible');
        if (match) {
          groupVisible++;
          totalVisible++;
          if (!firstRowAssigned) {
            row.classList.add('first-visible');
            firstRowAssigned = true;
          }
        }
      });
      group.hidden = groupVisible === 0;
    });

    const emptyCard = $('set-empty-card');
    if (emptyCard) emptyCard.hidden = totalVisible > 0;
  }

  function renderFooterHint() {
    const hintEl = $('foot-hint');
    const row = state.activeHintRow;
    if (state.activeView === 'settings' && row && !row.hidden) {
      const txt = state.lang === 'zh' ? row.dataset.hintZh : row.dataset.hintEn;
      if (txt) {
        hintEl.textContent = txt;
        hintEl.hidden = false;
        return;
      }
    }
    hintEl.hidden = true;
  }

  function wireSettingsHints() {
    const list = $('set-list');
    list.addEventListener('mouseover', (e) => {
      const row = e.target.closest('[data-hint-zh]');
      if (row && list.contains(row)) {
        state.activeHintRow = row;
        renderFooterHint();
      }
    });
    list.addEventListener('mouseleave', () => {
      const focused = document.activeElement && document.activeElement.closest
        ? document.activeElement.closest('[data-hint-zh]')
        : null;
      state.activeHintRow = (focused && list.contains(focused)) ? focused : null;
      renderFooterHint();
    });
    list.addEventListener('focusin', (e) => {
      const row = e.target.closest('[data-hint-zh]');
      if (row && list.contains(row)) {
        state.activeHintRow = row;
        renderFooterHint();
      }
    });
    list.addEventListener('focusout', () => {
      setTimeout(() => {
        const focused = document.activeElement && document.activeElement.closest
          ? document.activeElement.closest('[data-hint-zh]')
          : null;
        if (!focused || !list.contains(focused)) {
          state.activeHintRow = null;
          renderFooterHint();
        }
      }, 0);
    });
  }

  function getEffectiveProxyMode() {
    return (state.proxyData && state.proxyData.enabled) ? 'builtin' : 'direct';
  }

  async function selectProxyMode(mode) {
    closePop();
    const enable = mode === 'builtin';
    if (Boolean(state.proxyData && state.proxyData.enabled) === enable) {
      renderProxySettings();
      return;
    }
    await updateProxyConfig({ enabled: enable }, $('row-proxy-mode'));
    updateSettingsFilter();
  }

  function renderProxySettings() {
    const pickBtn = $('btn-proxy-pick-file');
    if (pickBtn) {
      pickBtn.hidden = !(state.overview && state.overview.canPickFolder);
    }
    const mode = getEffectiveProxyMode();
    document.querySelectorAll('#seg-proxy-mode .seg-btn').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.pmode === mode);
    });
    const d = state.proxyData;
    if (d) {
      const srcInput = $('f-builtin-proxy-source');
      if (document.activeElement !== srcInput) {
        srcInput.value = d.sourceInput || '';
      }
      const nodes = Array.isArray(d.nodes) ? d.nodes : [];
      const nodeBtn = $('btn-proxy-node');
      nodeBtn.disabled = nodes.length === 0;
      $('lbl-proxy-node').textContent = d.selectedNode || (nodes[0] ? nodes[0].name : t('set.proxyNodeEmpty'));
      const landLbl = $('lbl-proxy-landing');
      if (landLbl) {
        landLbl.textContent = d.landingProxy ? d.landingProxy : t('set.proxyLandingNone');
      }
      const testBtn = $('btn-proxy-test');
      if (testBtn && !state.proxyTesting) {
        testBtn.disabled = nodes.length === 0;
      }
    }
    const navProxyDot = $('nav-proxy-dot');
    if (navProxyDot) {
      navProxyDot.hidden = mode !== 'builtin';
    }
    if (state.activeView === 'settings' && state.activeTab === 'proxy') {
      updateSettingsFilter();
    }
  }

  function resetProxyTestResult() {
    const lbl = $('lbl-proxy-test-result');
    if (!lbl) return;
    lbl.textContent = t('set.proxyTestIdle');
    lbl.style.color = 'var(--t3)';
    lbl.title = '';
  }

  async function testProxyConnectivity() {
    const btn = $('btn-proxy-test');
    const lbl = $('lbl-proxy-test-result');
    if (!btn || !lbl || state.proxyTesting) return;
    state.proxyTesting = true;
    btn.disabled = true;
    btn.textContent = t('set.proxyTesting');
    lbl.textContent = t('set.proxyTesting');
    lbl.style.color = 'var(--t3)';
    lbl.title = '';
    try {
      const res = await api('/api/proxy/test', { method: 'POST' });
      if (res && res.ok) {
        const msg = t('set.proxyTestPass', {
          dns: res.dnsLatencyMs != null ? res.dnsLatencyMs : '-',
          http: res.httpLatencyMs != null ? res.httpLatencyMs : '-',
          ip: res.exitIP || '-'
        });
        lbl.textContent = msg;
        lbl.title = msg;
        lbl.style.color = 'var(--green)';
        pulseFlash($('row-builtin-proxy-test'));
      } else {
        const errDetail = (res && res.error) || 'Connection failed';
        const msg = t('set.proxyTestFail', { err: errDetail });
        lbl.textContent = msg;
        lbl.title = errDetail;
        lbl.style.color = 'var(--red)';
      }
    } catch (err) {
      const msg = t('set.proxyTestFail', { err: err.message });
      lbl.textContent = msg;
      lbl.title = err.message;
      lbl.style.color = 'var(--red)';
    } finally {
      state.proxyTesting = false;
      btn.textContent = t('set.proxyTestBtn');
      const nodes = (state.proxyData && state.proxyData.nodes) || [];
      btn.disabled = nodes.length === 0;
    }
  }

  async function loadProxyStatus() {
    try {
      state.proxyData = await api('/api/proxy');
      renderProxySettings();
    } catch {}
  }

  async function pickProxyYAMLFile() {
    const btn = $('btn-proxy-pick-file');
    btn.disabled = true;
    try {
      const prevUpdated = state.proxyData ? state.proxyData.updatedAt : null;
      state.proxyData = await api('/api/proxy/pick-file', { method: 'POST' });
      renderProxySettings();
      if (state.proxyData.updatedAt && state.proxyData.updatedAt !== prevUpdated) {
        pulseFlash($('row-builtin-proxy-source'));
        setStatus(t('status.proxyImported', { count: (state.proxyData.nodes || []).length }));
      }
    } catch (err) {
      setStatus(err.message, true);
    } finally {
      btn.disabled = false;
    }
  }

  async function importProxySource() {
    const raw = $('f-builtin-proxy-source').value.trim();
    if (!raw) return;
    const btn = $('btn-proxy-import');
    btn.disabled = true;
    btn.textContent = t('set.proxyImporting');
    try {
      const existingLanding = (state.proxyData && state.proxyData.landingProxy) || null;
      state.proxyData = await api('/api/proxy/import', {
        method: 'POST',
        body: JSON.stringify({
          sourceInput: raw,
          landingProxy: existingLanding
        })
      });
      renderProxySettings();
      pulseFlash($('row-builtin-proxy-source'));
      setStatus(t('status.proxyImported', { count: (state.proxyData.nodes || []).length }));
    } catch (err) {
      setStatus(err.message, true);
    } finally {
      btn.disabled = false;
      btn.textContent = t('set.proxyImport');
    }
  }

  async function updateProxyConfig(patch, flashRow) {
    try {
      state.proxyData = await api('/api/proxy', {
        method: 'PUT',
        body: JSON.stringify(patch)
      });
      resetProxyTestResult();
      renderProxySettings();
      if (flashRow) pulseFlash(flashRow);
      setStatus(t('status.saved'));
    } catch (err) {
      renderProxySettings();
      setStatus(err.message, true);
    }
  }

  function openProxyNodePop() {
    const nodes = (state.proxyData && state.proxyData.nodes) || [];
    if (!nodes.length) return;
    const current = state.proxyData.selectedNode;
    openPop('proxy-node', $('btn-proxy-node'), true, (pop) => {
      pop.innerHTML = '';
      const list = document.createElement('div');
      list.className = 'pop-list';
      nodes.forEach((n) => {
        const active = n.name === current;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (active ? ' sel' : '');
        btn.innerHTML =
          '<div class="pop-item-main">' +
            '<div class="pop-title-row">' +
              '<span class="pop-item-title">' + escapeHtml(n.name) + '</span>' +
              '<span class="pop-badge">' + escapeHtml(n.type) + '</span>' +
            '</div>' +
            '<div class="pop-item-desc">' + escapeHtml(n.server + ':' + n.port) + '</div>' +
          '</div>' +
          (active ? CHECK_SVG : '');
        btn.addEventListener('click', () => {
          closePop();
          if (!active) updateProxyConfig({ selectedNode: n.name }, $('row-builtin-proxy-node'));
        });
        list.appendChild(btn);
      });
      pop.appendChild(list);
    });
  }

  function openProxyLandingPop() {
    const nodes = (state.proxyData && state.proxyData.nodes) || [];
    const current = (state.proxyData && state.proxyData.landingProxy) || '';
    const primary = (state.proxyData && state.proxyData.selectedNode) || '';
    openPop('proxy-landing', $('btn-proxy-landing'), true, (pop) => {
      pop.innerHTML = '';
      const list = document.createElement('div');
      list.className = 'pop-list';

      const noneBtn = document.createElement('button');
      noneBtn.type = 'button';
      noneBtn.className = 'pop-item' + (!current ? ' sel' : '');
      noneBtn.innerHTML =
        '<div class="pop-title-row"><span class="pop-item-title">' + escapeHtml(t('set.proxyLandingNone')) + '</span></div>' +
        (!current ? CHECK_SVG : '');
      noneBtn.addEventListener('click', () => {
        closePop();
        if (current) updateProxyConfig({ landingProxy: '' }, $('row-builtin-proxy-landing'));
      });
      list.appendChild(noneBtn);

      nodes.forEach((n) => {
        if (n.name === primary) return;
        const active = n.name === current;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (active ? ' sel' : '');
        btn.innerHTML =
          '<div class="pop-item-main">' +
            '<div class="pop-title-row">' +
              '<span class="pop-item-title">' + escapeHtml(n.name) + '</span>' +
              '<span class="pop-badge">' + escapeHtml(n.type) + '</span>' +
            '</div>' +
            '<div class="pop-item-desc">' + escapeHtml(n.server + ':' + n.port) + '</div>' +
          '</div>' +
          (active ? CHECK_SVG : '');
        btn.addEventListener('click', () => {
          closePop();
          if (!active) updateProxyConfig({ landingProxy: n.name }, $('row-builtin-proxy-landing'));
        });
        list.appendChild(btn);
      });

      pop.appendChild(list);

      const sep = document.createElement('div');
      sep.className = 'pop-sep';
      pop.appendChild(sep);

      const form = document.createElement('form');
      form.className = 'pop-form';
      const inp = document.createElement('input');
      inp.type = 'text';
      inp.name = 'custom-landing-proxy';
      inp.className = 'pop-input';
      inp.placeholder = t('set.proxyLandingPlaceholder');
      inp.value = current.startsWith('socks') ? current : '';
      const submitBtn = document.createElement('button');
      submitBtn.type = 'submit';
      submitBtn.className = 'btn-sec';
      submitBtn.textContent = t('home.imageUse');
      form.append(inp, submitBtn);
      form.addEventListener('submit', (ev) => {
        ev.preventDefault();
        const val = inp.value.trim();
        closePop();
        updateProxyConfig({ landingProxy: val }, $('row-builtin-proxy-landing'));
      });
      pop.appendChild(form);
    });
  }

  function renderSetupBanner() {
    const banner = $('setup-banner');
    const d = state.setupData;
    if (!d || (d.ready && !d.running && !d.error)) {
      banner.hidden = true;
      return;
    }
    banner.hidden = false;
    $('setup-dot').className = 'dot ' + (d.error ? 'red' : (d.running ? 'green' : 'amber'));
    const btn = $('btn-setup-prepare');
    btn.disabled = Boolean(d.running);
    btn.textContent = d.running ? t('setup.preparingBtn') : t('setup.prepareBtn');

    const stepsHost = $('setup-steps');
    stepsHost.innerHTML = (d.items || []).map((item) => {
      const isActive = d.running && d.currentStep === item.id;
      const cls = item.installed ? 'is-done' : (isActive ? 'is-active' : '');
      const mark = item.installed ? '✓' : (isActive ? '…' : '○');
      const label = t('setup.step.' + item.id);
      return '<span class="setup-step ' + cls + '"><span>' + mark + '</span><span>' + escapeHtml(label) + '</span></span>';
    }).join('');

    const sub = $('setup-sub');
    if (d.error) {
      sub.hidden = false;
      sub.className = 'setup-sub is-err';
      sub.textContent = d.error;
    } else if (d.running && d.currentStep) {
      sub.hidden = false;
      sub.className = 'setup-sub';
      sub.textContent = t('setup.runningStep', { step: t('setup.step.' + d.currentStep) });
    } else {
      sub.hidden = true;
    }
  }

  async function loadSetupStatus() {
    try {
      const wasRunning = Boolean(state.setupData && state.setupData.running);
      state.setupData = await api('/api/setup');
      renderSetupBanner();
      if (state.setupData.running) {
        if (!state.setupTimer) {
          state.setupTimer = setInterval(loadSetupStatus, 1200);
        }
      } else {
        if (state.setupTimer) {
          clearInterval(state.setupTimer);
          state.setupTimer = null;
        }
        if (wasRunning && state.setupData.ready) {
          setStatus(t('setup.done'));
          pulseFlash($('primary-stage'));
          loadImages(true);
          Promise.all([loadConfigs(), loadProject()]);
        }
      }
    } catch {}
  }

  async function triggerSetupPrepare() {
    try {
      state.setupData = await api('/api/setup/prepare', { method: 'POST' });
      renderSetupBanner();
      if (state.setupData.running && !state.setupTimer) {
        state.setupTimer = setInterval(loadSetupStatus, 1200);
      }
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  function renderIssuesBanner() {
    const banner = $('issues-banner');
    const issues = state.projectIssues || [];
    if (!issues.length) {
      banner.hidden = true;
      return;
    }
    const first = issues[0];
    const key = first.kind === 'missing_bootstrap' ? 'home.issueBootstrap' : 'home.issueMount';
    let label = t(key, { path: first.rawValue });
    if (issues.length > 1) {
      label += t('home.issueMore', { total: issues.length, extra: issues.length - 1 });
    }
    const textEl = $('issues-banner-text');
    textEl.textContent = label;
    textEl.title = issues.map((item) => item.rawValue).join(', ');
    banner.hidden = false;
  }

  function findWorkspaceRow(wsPath) {
    const rows = $('workspaces-list').querySelectorAll('.ws-item');
    for (let i = 0; i < rows.length; i++) {
      if (rows[i].dataset.wsPath === wsPath) return rows[i];
    }
    return null;
  }

  function findAgentMeta(agentId) {
    const all = getInteractiveAgents();
    return all.find((a) => a.id === agentId) || { id: agentId, name: agentId, svg: GENERIC_AGENT_SVG };
  }

  function openRowAgentPop(ws, anchorBtn) {
    openPop('row-agent-' + ws.path, anchorBtn, true, (pop) => {
      pop.innerHTML = '';
      const cap = document.createElement('div');
      cap.className = 'pop-cap';
      cap.textContent = t('ws.pickAgentAria');
      pop.appendChild(cap);

      const list = document.createElement('div');
      list.className = 'pop-list';

      const allAgents = getInteractiveAgents();
      allAgents.forEach((agent) => {
        const active = agent.id === ws.defaultAgent;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'pop-item' + (active ? ' active' : '');
        btn.innerHTML =
          '<div class="pop-title-row">' +
            '<span class="pop-agent-lead">' +
              '<span class="agent-logo is-' + escapeHtml(agent.id) + '">' + agent.svg + '</span>' +
              '<span class="pop-item-title">' + escapeHtml(agent.name) + '</span>' +
            '</span>' +
            (active ? CHECK_SVG : '') +
          '</div>';
        btn.addEventListener('click', async () => {
          closePop();
          if (active) return;
          await setWorkspaceAgent(ws.path, agent);
        });
        list.appendChild(btn);
      });

      pop.appendChild(list);
    });
  }

  async function setWorkspaceAgent(wsPath, agent) {
    const isCurrent = state.overview && state.overview.workspacePath === wsPath;
    if (isCurrent) {
      applyConfigurations(getEnvLayers(), agent.id);
      syncUI();
      await commitProject({ rowEl: findWorkspaceRow(wsPath), force: true });
      return;
    }
    try {
      const proj = await api('/api/project?workspace=' + encodeURIComponent(wsPath));
      const nextSettings = cloneSettings(proj.settings || {});
      if (!nextSettings.agent || typeof nextSettings.agent !== 'object') {
        nextSettings.agent = {};
      }
      const interactiveIds = new Set(getInteractiveAgents().map((a) => a.id));
      const envLayers = (nextSettings.agent.configurations || []).filter((c) => !interactiveIds.has(c));
      nextSettings.agent.configurations = buildOrderedConfigs(envLayers, agent.id);
      await api('/api/project', {
        method: 'PUT',
        body: JSON.stringify({ workspacePath: wsPath, settings: buildPayload(nextSettings) })
      });
      await loadWorkspaces();
      pulseFlash(findWorkspaceRow(wsPath));
      setStatus(t('status.saved'));
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  function collapseDrawerEl(itemEl) {
    if (!itemEl) return;
    itemEl.classList.remove('is-expanded');
    const expBtn = itemEl.querySelector('.ws-expand-btn');
    if (expBtn) expBtn.setAttribute('aria-expanded', 'false');
    const wrap = itemEl.querySelector(':scope > .ws-drawer-wrap');
    if (!wrap) return;
    const cleanup = () => {
      if (!itemEl.classList.contains('is-expanded') && wrap.parentNode === itemEl) {
        wrap.remove();
      }
    };
    wrap.addEventListener('transitionend', (e) => {
      if (e.target === wrap && e.propertyName === 'grid-template-rows') cleanup();
    }, { once: true });
    setTimeout(cleanup, 260);
  }

  function syncExpandedDrawerLabels() {
    if (!state.expandedWorkspace) return;
    const itemEl = findWorkspaceRow(state.expandedWorkspace);
    if (!itemEl || !itemEl.querySelector('#btn-image-pick')) return;

    const a = getDraftAgent();
    const imgPill = formatImagePillLabel(a.image);
    const imgLbl = $('lbl-image-pick');
    const imgBtn = $('btn-image-pick');
    if (imgLbl) {
      imgLbl.textContent = imgPill.text;
      imgLbl.classList.toggle('is-mono', imgPill.isCustom);
    }
    if (imgBtn) imgBtn.title = imgPill.title;

    const envLayers = getEnvLayers();
    const comboKind = getEnvComboKind(envLayers);
    const envLbl = $('lbl-env-combo');
    if (envLbl) {
      envLbl.textContent = comboKind === 'standard'
        ? t('home.envStandardPill')
        : (comboKind === 'node24'
            ? t('home.envNodePill')
            : t('home.envCustomPill', { count: envLayers.length }));
    }

    const cpus = a.cpus || 1;
    const mem = formatGiB(a.memoryMiB || 1536);
    const compLbl = $('lbl-compute');
    if (compLbl) compLbl.textContent = t('home.computeFmt', { cpus, mem });

    const termLbl = $('lbl-terminal-pick');
    if (termLbl) termLbl.textContent = terminalDisplayName(state.selectedTerminal);

    const curProfile = a.profile || 'default';
    const curProfileLabel = curProfile === 'default' ? t('home.defaultChip') : curProfile;
    const profLbl = $('lbl-profile-pick');
    const profBtn = $('btn-profile-pick');
    if (profLbl) profLbl.textContent = t('home.profileBtnFmt', { name: curProfileLabel });
    if (profBtn) profBtn.title = curProfileLabel;
  }

  async function toggleWorkspaceDrawer(wsPath) {
    closePop();
    const prevPath = state.expandedWorkspace;
    if (prevPath === wsPath) {
      state.expandedWorkspace = null;
      collapseDrawerEl(findWorkspaceRow(wsPath));
      return;
    }

    if (prevPath) {
      collapseDrawerEl(findWorkspaceRow(prevPath));
    }

    state.expandedWorkspace = wsPath;
    const items = getWorkspaceListItems();
    const ws = items.find((item) => item.path === wsPath);
    const itemEl = findWorkspaceRow(wsPath);
    if (ws && itemEl) {
      const staleWrap = itemEl.querySelector(':scope > .ws-drawer-wrap');
      if (staleWrap) staleWrap.remove();
      const wrap = buildWorkspaceDrawerWrap(ws, items.length);
      itemEl.appendChild(wrap);
      void itemEl.offsetHeight;
      itemEl.classList.add('is-expanded');
      const expBtn = itemEl.querySelector('.ws-expand-btn');
      if (expBtn) expBtn.setAttribute('aria-expanded', 'true');
    }

    const isCurrent = state.overview && state.overview.workspacePath === wsPath;
    if (!isCurrent) {
      try {
        const data = await api('/api/workspaces/select', {
          method: 'POST',
          body: JSON.stringify({ path: wsPath })
        });
        state.workspaces = data;
        await Promise.all([loadOverview(), loadProject()]);
      } catch (err) {
        setStatus(err.message, true);
      }
    }
  }

  async function removeWorkspaceFromList(wsPath) {
    closePop();
    try {
      const data = await api('/api/workspaces/remove', {
        method: 'POST',
        body: JSON.stringify({ path: wsPath })
      });
      state.workspaces = data;
      if (state.expandedWorkspace === wsPath) {
        state.expandedWorkspace = null;
      }
      await Promise.all([loadOverview(), loadProject()]);
      setStatus(t('status.saved'));
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  function buildWorkspaceDrawerWrap(ws, totalCount) {
    const isCurrent = state.overview && state.overview.workspacePath === ws.path;
    const a = isCurrent ? getDraftAgent() : {
      image: ws.image || null,
      cpus: ws.cpus || 1,
      memoryMiB: ws.memoryMiB || 1536,
      profile: ws.profile || 'default'
    };
    const wrap = document.createElement('div');
    wrap.className = 'ws-drawer-wrap';
    const inner = document.createElement('div');
    inner.className = 'ws-drawer-inner';
    const drawer = document.createElement('div');
    drawer.className = 'ws-drawer';

    const imgPill = formatImagePillLabel(a.image);
    const envLayers = isCurrent ? getEnvLayers() : (ws.envLayers || []);
    const comboKind = getEnvComboKind(envLayers);
    const envLabel = comboKind === 'standard'
      ? t('home.envStandardPill')
      : (comboKind === 'node24'
          ? t('home.envNodePill')
          : t('home.envCustomPill', { count: envLayers.length }));
    const cpus = a.cpus || 1;
    const mem = formatGiB(a.memoryMiB || 1536);
    const computeLabel = t('home.computeFmt', { cpus, mem });
    const termLabel = terminalDisplayName(state.selectedTerminal);
    const curProfile = a.profile || 'default';
    const curProfileLabel = curProfile === 'default' ? t('home.defaultChip') : curProfile;
    const profileBtnLabel = t('home.profileBtnFmt', { name: curProfileLabel });

    drawer.innerHTML =
      '<div class="sub-head">' +
        '<span class="sub-cap">' + escapeHtml(t('home.subCap')) + '</span>' +
        '<div class="sub-tools">' +
          '<button type="button" class="sub-pill" id="btn-profile-pick" aria-haspopup="dialog" aria-expanded="false" title="' + escapeHtml(curProfileLabel) + '">' +
            '<span class="sub-pill-lbl" id="lbl-profile-pick">' + escapeHtml(profileBtnLabel) + '</span>' +
            '<svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="sub-chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>' +
          '</button>' +
          '<button type="button" class="sub-pill sub-pill-shell" id="btn-open-shell">' +
            '<span>' + escapeHtml(t('home.shellBtn')) + '</span>' +
            '<svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="sub-chev" aria-hidden="true"><path d="M4.5 2.75 7.75 6 4.5 9.25"/></svg>' +
          '</button>' +
        '</div>' +
      '</div>' +
      '<div class="sub-grid">' +
        '<button type="button" class="sub-cell" id="btn-image-pick" aria-haspopup="dialog" aria-expanded="false" title="' + escapeHtml(imgPill.title) + '">' +
          '<span class="sub-key">' + escapeHtml(t('home.baseImage')) + '</span>' +
          '<span class="sub-val-wrap">' +
            '<span class="sub-val' + (imgPill.isCustom ? ' is-mono' : '') + '" id="lbl-image-pick">' + escapeHtml(imgPill.text) + '</span>' +
            '<svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="sub-chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>' +
          '</span>' +
        '</button>' +
        '<button type="button" class="sub-cell" id="btn-env-combo" aria-haspopup="dialog" aria-expanded="false">' +
          '<span class="sub-key">' + escapeHtml(t('home.envCombo')) + '</span>' +
          '<span class="sub-val-wrap">' +
            '<span class="sub-val" id="lbl-env-combo">' + escapeHtml(envLabel) + '</span>' +
            '<svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="sub-chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>' +
          '</span>' +
        '</button>' +
        '<button type="button" class="sub-cell" id="btn-compute" aria-haspopup="dialog" aria-expanded="false">' +
          '<span class="sub-key">' + escapeHtml(t('home.compute')) + '</span>' +
          '<span class="sub-val-wrap">' +
            '<span class="sub-val" id="lbl-compute">' + escapeHtml(computeLabel) + '</span>' +
            '<svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="sub-chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>' +
          '</span>' +
        '</button>' +
        '<button type="button" class="sub-cell" id="btn-terminal-pick" aria-haspopup="dialog" aria-expanded="false">' +
          '<span class="sub-key">' + escapeHtml(t('home.terminal')) + '</span>' +
          '<span class="sub-val-wrap">' +
            '<span class="sub-val" id="lbl-terminal-pick">' + escapeHtml(termLabel) + '</span>' +
            '<svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" class="sub-chev" aria-hidden="true"><path d="M3 4.5 6 7.5l3-3"/></svg>' +
          '</span>' +
        '</button>' +
      '</div>';

    const foot = document.createElement('div');
    foot.className = 'ws-drawer-foot';
    const links = document.createElement('div');
    links.className = 'ws-drawer-links';

    if (state.overview && state.overview.canRevealInFinder) {
      const revealBtn = document.createElement('button');
      revealBtn.type = 'button';
      revealBtn.className = 'ws-drawer-link';
      revealBtn.textContent = t('ws.reveal');
      revealBtn.addEventListener('click', () => revealPath(ws.path));
      links.appendChild(revealBtn);
    }

    const advBtn = document.createElement('button');
    advBtn.type = 'button';
    advBtn.className = 'ws-drawer-link';
    advBtn.textContent = t('ws.advanced');
    advBtn.addEventListener('click', () => {
      closePop();
      setView('settings');
    });
    links.appendChild(advBtn);
    foot.appendChild(links);

    if (totalCount > 1) {
      const rmBtn = document.createElement('button');
      rmBtn.type = 'button';
      rmBtn.className = 'ws-drawer-link danger';
      rmBtn.textContent = t('ws.remove');
      rmBtn.addEventListener('click', () => removeWorkspaceFromList(ws.path));
      foot.appendChild(rmBtn);
    }

    drawer.appendChild(foot);

    drawer.querySelector('#btn-profile-pick').addEventListener('click', (e) => {
      e.stopPropagation();
      openProfilePop();
    });
    drawer.querySelector('#btn-image-pick').addEventListener('click', (e) => {
      e.stopPropagation();
      openImagePop();
    });
    drawer.querySelector('#btn-env-combo').addEventListener('click', (e) => {
      e.stopPropagation();
      openEnvComboPop();
    });
    drawer.querySelector('#btn-compute').addEventListener('click', (e) => {
      e.stopPropagation();
      openComputePop();
    });
    drawer.querySelector('#btn-terminal-pick').addEventListener('click', (e) => {
      e.stopPropagation();
      openTerminalPop();
    });
    drawer.querySelector('#btn-open-shell').addEventListener('click', (e) => {
      e.stopPropagation();
      runLaunch({ mode: 'sh', workspacePath: ws.path }, drawer.querySelector('#btn-open-shell'));
    });

    inner.appendChild(drawer);
    wrap.appendChild(inner);
    return wrap;
  }

  function getWorkspaceListItems() {
    if (state.workspaces && Array.isArray(state.workspaces.workspaces) && state.workspaces.workspaces.length) {
      return state.workspaces.workspaces;
    }
    if (state.overview && state.overview.workspacePath) {
      return [{
        path: state.overview.workspacePath,
        name: basename(state.overview.workspacePath),
        defaultAgent: getPrimaryAgent(),
        envLayers: getEnvLayers(),
        issueCount: (state.projectIssues || []).length
      }];
    }
    return [];
  }

  function renderWorkspacesList() {
    const host = $('workspaces-list');
    const items = getWorkspaceListItems();
    const runningSet = new Set((state.workspaces && state.workspaces.runningWorkspaces) || []);
    $('mon-live-dot').hidden = runningSet.size === 0;
    $('ws-count').textContent = String(items.length);

    const existingRows = Array.from(host.querySelectorAll(':scope > .ws-item'));
    const sameOrder =
      existingRows.length === items.length &&
      existingRows.every((el, idx) => el.dataset.wsPath === items[idx].path);

    if (sameOrder) {
      items.forEach((ws, idx) => {
        const itemEl = existingRows[idx];
        const isExpanded = state.expandedWorkspace === ws.path;
        const isCurrent = state.overview && state.overview.workspacePath === ws.path;
        const activeAgentId = isCurrent ? getPrimaryAgent() : (ws.defaultAgent || 'claude');
        const agent = findAgentMeta(activeAgentId);

        const pickBtn = itemEl.querySelector('.ws-agent-pick');
        if (pickBtn) {
          pickBtn.dataset.agentId = activeAgentId;
          pickBtn.title = t('ws.pickAgentAria') + ' · ' + agent.name;
          pickBtn.setAttribute('aria-label', agent.name + ' · ' + t('ws.pickAgentAria'));
        }
        const goBtn = itemEl.querySelector('.ws-launch-go');
        if (goBtn) {
          goBtn.dataset.agentId = activeAgentId;
          goBtn.dataset.envLayers = JSON.stringify(isCurrent ? getEnvLayers() : (ws.envLayers || []));
          goBtn.title = t('home.launch') + ' ' + agent.name;
          const logoEl = goBtn.querySelector('.agent-logo');
          if (logoEl) {
            logoEl.className = 'agent-logo is-' + activeAgentId;
            logoEl.innerHTML = agent.svg;
          }
          const textEl = goBtn.querySelector('.ws-launch-lbl');
          if (textEl && !goBtn.disabled) textEl.textContent = t('home.launch');
        }

        const titleLine = itemEl.querySelector('.ws-title-line');
        if (titleLine) {
          const isRunning = runningSet.has(ws.path);
          const liveChip = titleLine.querySelector('.ws-live-chip');
          if (isRunning && !liveChip) {
            const chip = document.createElement('span');
            chip.className = 'ws-live-chip';
            chip.innerHTML = '<span class="dot green" aria-hidden="true"></span><span>' + escapeHtml(t('mon.running')) + '</span>';
            titleLine.appendChild(chip);
          } else if (!isRunning && liveChip) {
            liveChip.remove();
          }
          const hasDot = Boolean(titleLine.querySelector('.dot.amber'));
          const needDot = (isCurrent ? (state.projectIssues || []).length : (ws.issueCount || 0)) > 0;
          if (needDot && !hasDot) {
            const dot = document.createElement('span');
            dot.className = 'dot amber';
            dot.setAttribute('aria-hidden', 'true');
            titleLine.appendChild(dot);
          } else if (!needDot && hasDot) {
            titleLine.querySelector('.dot.amber').remove();
          }
        }

        if (isExpanded && !itemEl.querySelector(':scope > .ws-drawer-wrap')) {
          const wrap = buildWorkspaceDrawerWrap(ws, items.length);
          itemEl.appendChild(wrap);
          itemEl.classList.add('is-expanded');
        }
      });
      syncExpandedDrawerLabels();
      return;
    }

    host.innerHTML = '';

    items.forEach((ws) => {
      const isExpanded = state.expandedWorkspace === ws.path;
      const isCurrent = state.overview && state.overview.workspacePath === ws.path;
      const activeAgentId = isCurrent ? getPrimaryAgent() : (ws.defaultAgent || 'claude');
      const agent = findAgentMeta(activeAgentId);

      const itemEl = document.createElement('div');
      itemEl.className = 'ws-item' + (isExpanded ? ' is-expanded' : '');
      itemEl.dataset.wsPath = ws.path;

      const row = document.createElement('div');
      row.className = 'ws-row';

      const left = document.createElement('div');
      left.className = 'ws-left';
      left.innerHTML =
        '<span class="ws-icon" aria-hidden="true">' +
          '<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2 4.5A1.5 1.5 0 0 1 3.5 3h2.6a1.5 1.5 0 0 1 1.1.48l.82.9A1 1 0 0 0 8.76 4.7H12.5A1.5 1.5 0 0 1 14 6.2v5.3a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.5v-7Z"/></svg>' +
        '</span>' +
        '<div class="ws-meta">' +
          '<div class="ws-title-line">' +
            '<span class="ws-name">' + escapeHtml(ws.name || basename(ws.path)) + '</span>' +
            (runningSet.has(ws.path)
              ? '<span class="ws-live-chip"><span class="dot green" aria-hidden="true"></span><span>' + escapeHtml(t('mon.running')) + '</span></span>'
              : '') +
            (ws.issueCount > 0 ? '<span class="dot amber" aria-hidden="true"></span>' : '') +
          '</div>' +
          '<div class="ws-path" title="' + escapeHtml(ws.path) + '">' + escapeHtml(shortenHomePath(ws.path)) + '</div>' +
        '</div>';

      left.addEventListener('click', () => {
        toggleWorkspaceDrawer(ws.path);
      });

      const actions = document.createElement('div');
      actions.className = 'ws-row-actions';

      const split = document.createElement('div');
      split.className = 'ws-launch-split';

      const goBtn = document.createElement('button');
      goBtn.type = 'button';
      goBtn.className = 'ws-launch-go';
      goBtn.dataset.agentId = activeAgentId;
      goBtn.dataset.envLayers = JSON.stringify(isCurrent ? getEnvLayers() : (ws.envLayers || []));
      goBtn.title = t('home.launch') + ' ' + agent.name;
      goBtn.innerHTML =
        '<span class="agent-logo is-' + escapeHtml(activeAgentId) + '">' + agent.svg + '</span>' +
        '<span class="ws-launch-lbl">' + escapeHtml(t('home.launch')) + '</span>';
      goBtn.addEventListener('click', (e) => {
        e.stopPropagation();
        const curAgent = findAgentMeta(goBtn.dataset.agentId || activeAgentId);
        let curLayers = [];
        try { curLayers = JSON.parse(goBtn.dataset.envLayers || '[]'); } catch {}
        runLaunch({
          mode: 'run',
          agent: curAgent,
          workspacePath: ws.path,
          envLayers: curLayers
        }, goBtn);
      });

      const sep = document.createElement('span');
      sep.className = 'ws-split-sep';
      sep.setAttribute('aria-hidden', 'true');

      const pickBtn = document.createElement('button');
      pickBtn.type = 'button';
      pickBtn.className = 'ws-agent-pick';
      pickBtn.dataset.agentId = activeAgentId;
      pickBtn.title = t('ws.pickAgentAria') + ' · ' + agent.name;
      pickBtn.setAttribute('aria-label', agent.name + ' · ' + t('ws.pickAgentAria'));
      pickBtn.setAttribute('aria-haspopup', 'dialog');
      pickBtn.setAttribute('aria-expanded', 'false');
      pickBtn.innerHTML = CHEV_DOWN_SVG;
      pickBtn.addEventListener('click', (e) => {
        e.stopPropagation();
        openRowAgentPop({ path: ws.path, defaultAgent: pickBtn.dataset.agentId || activeAgentId }, split);
      });

      split.append(goBtn, sep, pickBtn);

      const expBtn = document.createElement('button');
      expBtn.type = 'button';
      expBtn.className = 'ws-expand-btn';
      expBtn.title = t('ws.expandAria');
      expBtn.setAttribute('aria-label', t('ws.expandAria'));
      expBtn.setAttribute('aria-expanded', isExpanded ? 'true' : 'false');
      expBtn.innerHTML = SLIDERS_SVG;
      expBtn.addEventListener('click', (e) => {
        e.stopPropagation();
        toggleWorkspaceDrawer(ws.path);
      });

      actions.append(split, expBtn);
      row.append(left, actions);
      itemEl.appendChild(row);

      if (isExpanded) {
        itemEl.appendChild(buildWorkspaceDrawerWrap(ws, items.length));
      }

      host.appendChild(itemEl);
    });
  }

  function openLaunchGuardPop(anchorBtn, launchOpts) {
    openPop('launch-guard', anchorBtn, true, (pop) => {
      pop.innerHTML = '';
      const cap = document.createElement('div');
      cap.className = 'pop-cap';
      cap.textContent = t('home.guardCap');
      pop.appendChild(cap);

      const list = document.createElement('div');
      list.className = 'pop-list';

      const fixBtn = document.createElement('button');
      fixBtn.type = 'button';
      fixBtn.className = 'pop-item';
      fixBtn.innerHTML =
        '<div class="pop-title-row">' +
          '<span class="pop-item-title" style="font-weight:500">' + escapeHtml(t('home.guardFixLaunch')) + '</span>' +
          '<span class="pop-badge">' + escapeHtml(t('home.recommendedBadge')) + '</span>' +
        '</div>';
      fixBtn.addEventListener('click', async () => {
        closePop();
        stripBrokenProjectPaths();
        syncUI();
        const ok = await commitProject({ silent: true, force: true });
        if (!ok) return;
        await executeLaunch(launchOpts, anchorBtn);
      });
      list.appendChild(fixBtn);

      const directBtn = document.createElement('button');
      directBtn.type = 'button';
      directBtn.className = 'pop-item';
      directBtn.innerHTML =
        '<span class="pop-item-title">' + escapeHtml(t('home.guardLaunchAnyway')) + '</span>';
      directBtn.addEventListener('click', async () => {
        closePop();
        await executeLaunch(launchOpts, anchorBtn);
      });
      list.appendChild(directBtn);

      pop.appendChild(list);
    });
  }

  async function runLaunch(opts, anchorBtn) {
    const targetWs = opts.workspacePath || (state.overview && state.overview.workspacePath) || null;
    const isCurrentWs = !targetWs || (state.overview && state.overview.workspacePath === targetWs);
    if (isCurrentWs && (state.projectIssues || []).length > 0) {
      openLaunchGuardPop(anchorBtn, opts);
      return;
    }
    await executeLaunch(opts, anchorBtn);
  }

  async function executeLaunch(opts, btn) {
    const isRun = opts.mode === 'run';
    const agent = opts.agent || null;
    const targetWs = opts.workspacePath || (state.overview && state.overview.workspacePath) || null;
    const isCurrentWs = !targetWs || (state.overview && state.overview.workspacePath === targetWs);
    const layers = Array.isArray(opts.envLayers) ? opts.envLayers : getEnvLayers();
    const launchConfigs = isRun && agent
      ? buildOrderedConfigs(layers, agent.id).join(',')
      : undefined;

    if (btn) {
      btn.disabled = true;
      if (isRun) {
        const lbl = btn.querySelector('.ws-launch-lbl');
        if (lbl) lbl.textContent = t('home.launching');
        else btn.textContent = t('home.launching');
      }
    }
    try {
      if (isCurrentWs && !state.projectExists) {
        const ok = await commitProject({ silent: true, force: true });
        if (!ok) return;
      }
      const payload = {
        mode: opts.mode,
        terminal: state.selectedTerminal
      };
      if (targetWs) payload.workspacePath = targetWs;
      if (launchConfigs) payload.configurations = launchConfigs;
      const res = await api('/api/launch', {
        method: 'POST',
        body: JSON.stringify(payload)
      });
      const flashTarget = targetWs ? findWorkspaceRow(targetWs) : $('primary-stage');
      if (res.copyOnly) {
        try {
          await navigator.clipboard.writeText(res.command);
          if (flashTarget) pulseFlash(flashTarget);
          setStatus(t('status.copiedLaunchCmd'));
        } catch {
          setStatus(t('status.copyFailed'), true);
        }
      } else {
        const termName = terminalDisplayName(res.terminalId || state.selectedTerminal);
        const targetName = isRun && agent ? agent.name : t('home.shellBtn');
        if (flashTarget) pulseFlash(flashTarget);
        setStatus(t('status.launchedInTerminal', { terminal: termName, target: targetName }));
      }
    } catch (err) {
      setStatus(err.message, true);
    } finally {
      if (btn) {
        btn.disabled = false;
        if (isRun) {
          const lbl = btn.querySelector('.ws-launch-lbl');
          if (lbl) lbl.textContent = t('home.launch');
          else btn.textContent = t('home.launch');
        }
      }
    }
  }

  function collectEnvFromDOM() {
    const env = {};
    document.querySelectorAll('#env-rows .env-row').forEach((row) => {
      const k = row.querySelector('.env-key').value.trim();
      const v = row.querySelector('.env-val').value;
      if (k) env[k] = v;
    });
    return Object.keys(env).length ? env : null;
  }

  function buildEnvRowElement(key, value) {
    const row = document.createElement('div');
    row.className = 'env-row';
    row.innerHTML =
      '<input name="env-key" class="set-input env-key" placeholder="' + escapeHtml(t('set.envKeyPlaceholder')) + '" spellcheck="false" value="' + escapeHtml(key) + '">' +
      '<span class="env-eq">=</span>' +
      '<input name="env-val" class="set-input env-val" placeholder="' + escapeHtml(t('set.envValPlaceholder')) + '" spellcheck="false" value="' + escapeHtml(value) + '">' +
      '<button type="button" class="icon-btn env-del" aria-label="' + escapeHtml(t('set.removeEnvAria')) + '">' +
        '<svg width="12" height="12" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" aria-hidden="true"><path d="m3 3 6 6M9 3l-6 6"/></svg>' +
      '</button>';

    const inputs = row.querySelectorAll('input');
    const saveEnvRow = async () => {
      getDraftAgent().environment = collectEnvFromDOM();
      await commitProject({ rowEl: row, statusKey: 'status.savedNext' });
    };

    inputs.forEach((inp) => {
      inp.addEventListener('change', saveEnvRow);
      inp.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') {
          e.preventDefault();
          saveEnvRow();
        } else if (e.key === 'Escape') {
          e.preventDefault();
          e.stopPropagation();
          renderEnvRows(getSavedAgent().environment || {});
          inp.blur();
        }
      });
    });

    row.querySelector('.env-del').addEventListener('click', async () => {
      const host = $('env-rows');
      row.remove();
      if (!host.children.length) {
        host.appendChild(buildEnvRowElement('', ''));
      }
      getDraftAgent().environment = collectEnvFromDOM();
      await commitProject({ rowEl: $('row-env-head'), statusKey: 'status.savedNext' });
    });

    return row;
  }

  function renderEnvRows(envObj) {
    const host = $('env-rows');
    host.innerHTML = '';
    const entries = Object.entries(envObj || {});
    if (!entries.length) {
      host.appendChild(buildEnvRowElement('', ''));
      return;
    }
    entries.forEach(([k, v]) => {
      host.appendChild(buildEnvRowElement(k, v));
    });
  }

  function bindTextSetting(inputId, rowId, applyFn, revertValueFn) {
    const el = $(inputId);
    const row = $(rowId);

    const commit = async () => {
      const ok = applyFn(el.value.trim());
      if (ok === false) return;
      await commitProject({ rowEl: row, inputEls: [el], statusKey: 'status.savedNext' });
    };

    el.addEventListener('change', commit);
    el.addEventListener('blur', () => {
      if (el.classList.contains('is-invalid') && el.value.trim() === revertValueFn()) {
        el.classList.remove('is-invalid');
        if ($('status').classList.contains('err')) setStatus('');
      }
    });
    el.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        e.preventDefault();
        commit();
      } else if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        state.draft = cloneSettings(state.saved);
        el.classList.remove('is-invalid');
        el.value = revertValueFn();
        if ($('status').classList.contains('err')) setStatus('');
        syncUI();
        el.blur();
      }
    });
  }

  function wireSettingsInputs() {
    $('btn-mount-scheme').addEventListener('click', (e) => {
      e.stopPropagation();
      openMountSchemePop();
    });

    bindTextSetting(
      'f-excludes',
      'row-excludes',
      (val) => {
        const list = parseCsvList(val);
        getDraftAgent().excludes = list.length ? list : null;
      },
      () => (getSavedAgent().excludes || []).join(', ')
    );

    bindTextSetting(
      'f-mounts',
      'row-mounts',
      (val) => {
        const list = parseCsvList(val);
        getDraftAgent().additionalMounts = list.length ? list : null;
      },
      () => (getSavedAgent().additionalMounts || []).join(', ')
    );

    $('btn-add-env').addEventListener('click', () => {
      const host = $('env-rows');
      const rows = host.querySelectorAll('.env-row');
      for (let i = 0; i < rows.length; i++) {
        const keyInput = rows[i].querySelector('.env-key');
        const valInput = rows[i].querySelector('.env-val');
        if (!keyInput.value.trim() && !valInput.value) {
          keyInput.focus();
          return;
        }
      }
      const next = buildEnvRowElement('', '');
      host.appendChild(next);
      next.querySelector('.env-key').focus();
    });

    const commitSocksPair = async (activeEl, rowEl) => {
      const proxy = $('f-socks5-proxy').value.trim() || null;
      const dns = $('f-socks5-dns').value.trim() || null;
      const a = getDraftAgent();
      a.socks5Proxy = proxy;
      a.socks5Dns = dns;
      const ok = await commitProject({
        rowEl,
        inputEls: [activeEl],
        statusKey: 'status.savedNext'
      });
      if (ok) {
        $('f-socks5-proxy').classList.remove('is-invalid');
        $('f-socks5-dns').classList.remove('is-invalid');
      }
    };

    [
      ['f-socks5-proxy', 'row-socks5-proxy', () => getSavedAgent().socks5Proxy || ''],
      ['f-socks5-dns', 'row-socks5-dns', () => getSavedAgent().socks5Dns || '']
    ].forEach(([id, rowId, revFn]) => {
      const el = $(id);
      const row = $(rowId);
      el.addEventListener('change', () => commitSocksPair(el, row));
      el.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') {
          e.preventDefault();
          commitSocksPair(el, row);
        } else if (e.key === 'Escape') {
          e.preventDefault();
          e.stopPropagation();
          state.draft = cloneSettings(state.saved);
          el.classList.remove('is-invalid');
          el.value = revFn();
          if ($('status').classList.contains('err')) setStatus('');
          syncUI();
          el.blur();
        }
      });
    });

    bindTextSetting(
      'f-hostname',
      'row-hostname',
      (val) => { getDraftAgent().hostname = val || null; },
      () => getSavedAgent().hostname || ''
    );

    bindTextSetting(
      'f-timezone',
      'row-timezone',
      (val) => { getDraftAgent().timezone = val || null; },
      () => getSavedAgent().timezone || ''
    );

    bindTextSetting(
      'f-locale',
      'row-locale',
      (val) => { getDraftAgent().locale = val || null; },
      () => getSavedAgent().locale || ''
    );

    bindTextSetting(
      'f-raw-configs',
      'row-raw-configs',
      (val) => {
        const list = parseCsvList(val);
        getDraftAgent().configurations = list.length ? list : null;
      },
      () => (getSavedAgent().configurations || []).join(', ')
    );

    bindTextSetting(
      'f-image',
      'row-image',
      (val) => { getDraftAgent().image = val || null; },
      () => getSavedAgent().image || ''
    );

    bindTextSetting(
      'f-docker-runtime',
      'row-docker-runtime',
      (val) => { state.draft.docker = val ? { runtime: val } : null; },
      () => (state.saved && state.saved.docker && state.saved.docker.runtime) || ''
    );

    bindTextSetting(
      'f-bootstrap',
      'row-bootstrap',
      (val) => { getDraftAgent().bootstrap = val || null; },
      () => getSavedAgent().bootstrap || ''
    );

    $('f-respect-entrypoint').addEventListener('change', async (e) => {
      getDraftAgent().respectImageEntrypoint = e.target.checked ? true : null;
      await commitProject({ rowEl: $('row-respect-entrypoint'), statusKey: 'status.savedNext' });
    });

    bindTextSetting(
      'f-default-args',
      'row-default-args',
      (val) => {
        const list = parseCsvList(val);
        getDraftAgent().defaultArguments = list.length ? list : null;
      },
      () => (getSavedAgent().defaultArguments || []).join(', ')
    );

    bindTextSetting(
      'f-additional-args',
      'row-additional-args',
      (val) => {
        const list = parseCsvList(val);
        getDraftAgent().additionalArguments = list.length ? list : null;
      },
      () => (getSavedAgent().additionalArguments || []).join(', ')
    );

    const commitMcpGroup = async (rowEl) => {
      const upstreamEl = $('f-mcp-upstream');
      const portEl = $('f-mcp-port');
      const aliasEl = $('f-mcp-alias');
      const upstream = upstreamEl.value.trim();
      const portRaw = portEl.value.trim();
      const alias = aliasEl.value.trim();

      if (!upstream && (portRaw || alias)) {
        upstreamEl.classList.add('is-invalid');
        setStatus(t('err.mcpUpstreamRequired'), true);
        return;
      }

      upstreamEl.classList.remove('is-invalid');
      const a = getDraftAgent();
      if (upstream) {
        a.mcpProxy = {
          upstream,
          port: portRaw ? Number(portRaw) : null,
          aliasHostname: alias || null
        };
      } else {
        a.mcpProxy = null;
      }
      await commitProject({
        rowEl,
        inputEls: [upstreamEl, portEl, aliasEl],
        statusKey: 'status.savedNext'
      });
    };

    [
      ['f-mcp-upstream', 'row-mcp-upstream', () => (getSavedAgent().mcpProxy && getSavedAgent().mcpProxy.upstream) || ''],
      ['f-mcp-port', 'row-mcp-port', () => {
        const p = getSavedAgent().mcpProxy && getSavedAgent().mcpProxy.port;
        return p !== null && p !== undefined ? String(p) : '';
      }],
      ['f-mcp-alias', 'row-mcp-alias', () => (getSavedAgent().mcpProxy && getSavedAgent().mcpProxy.aliasHostname) || '']
    ].forEach(([id, rowId, revFn]) => {
      const el = $(id);
      const row = $(rowId);
      el.addEventListener('change', () => commitMcpGroup(row));
      el.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') {
          e.preventDefault();
          commitMcpGroup(row);
        } else if (e.key === 'Escape') {
          e.preventDefault();
          e.stopPropagation();
          state.draft = cloneSettings(state.saved);
          $('f-mcp-upstream').classList.remove('is-invalid');
          el.classList.remove('is-invalid');
          el.value = revFn();
          if ($('status').classList.contains('err')) setStatus('');
          syncUI();
          el.blur();
        }
      });
    });

    $('f-acp-bridge').addEventListener('change', async (e) => {
      getDraftAgent().acp = e.target.checked ? { bridgeHostStdioMcp: true } : null;
      await commitProject({ rowEl: $('row-acp-bridge'), statusKey: 'status.savedNext' });
    });

    $('btn-copy-json').addEventListener('click', () => copyText(serializedJSON(state.draft)));
  }

  function syncUI() {
    const a = getDraftAgent();

    if (state.overview) {
      document.body.classList.toggle('native-window', Boolean(state.overview.isNativeWindow));
      const wsFull = state.overview.workspacePath || '';
      const wsBase = basename(wsFull);

      $('set-ws-name').textContent = wsBase;
      const setFileFull = wsFull
        ? (wsFull.replace(/\/+$/, '') + '/.agentc/settings.json')
        : (state.projectSettingsPath || '.agentc/settings.json');
      $('set-ws-path').textContent = shortenHomePath(setFileFull);
      $('set-ws-path').title = setFileFull;

      const rt = (state.overview.runtime || '').toLowerCase();
      $('runtime-label').textContent = rt === 'apple' ? 'Apple' : (rt === 'docker' ? 'Docker' : (state.overview.runtime || 'Apple'));
      $('runtime-dot').className = 'dot ' + (state.overview.runtime ? 'green' : 'amber');
    }

    renderSetupBanner();
    renderIssuesBanner();
    renderProxySettings();
    if (state.activeView === 'settings') updateSettingsFilter();

    renderWorkspacesList();

    $('json-path').textContent = shortenHomePath(state.projectSettingsPath || '.agentc/settings.json');
    $('json-path').title = state.projectSettingsPath || '.agentc/settings.json';
    $('json-code').textContent = serializedJSON(state.draft);

    const scheme = a.mountPathScheme || '';
    if (scheme === 'workspace') $('lbl-mount-scheme').textContent = t('set.mountScheme.workspace');
    else if (scheme === 'host') $('lbl-mount-scheme').textContent = t('set.mountScheme.host');
    else $('lbl-mount-scheme').textContent = t('set.mountScheme.default');

    const setIfIdle = (id, val) => {
      const el = $(id);
      if (el && document.activeElement !== el && !el.classList.contains('is-invalid')) {
        el.value = val;
      }
    };

    const dk = state.draft.docker || {};
    const mcp = a.mcpProxy || {};
    const acp = a.acp || {};

    setIfIdle('f-excludes', (a.excludes || []).join(', '));
    setIfIdle('f-mounts', (a.additionalMounts || []).join(', '));
    setIfIdle('f-socks5-proxy', a.socks5Proxy || '');
    setIfIdle('f-socks5-dns', a.socks5Dns || '');
    setIfIdle('f-hostname', a.hostname || '');
    setIfIdle('f-timezone', a.timezone || '');
    setIfIdle('f-locale', a.locale || '');
    setIfIdle('f-raw-configs', (a.configurations || []).join(', '));
    setIfIdle('f-image', a.image || '');
    setIfIdle('f-docker-runtime', dk.runtime || '');
    setIfIdle('f-bootstrap', a.bootstrap || '');
    $('f-respect-entrypoint').checked = Boolean(a.respectImageEntrypoint);
    setIfIdle('f-default-args', (a.defaultArguments || []).join(', '));
    setIfIdle('f-additional-args', (a.additionalArguments || []).join(', '));
    setIfIdle('f-mcp-upstream', mcp.upstream || '');
    setIfIdle('f-mcp-port', mcp.port !== null && mcp.port !== undefined ? String(mcp.port) : '');
    setIfIdle('f-mcp-alias', mcp.aliasHostname || '');
    $('f-acp-bridge').checked = Boolean(acp.bridgeHostStdioMcp);
  }

  function renderDataTab() {
    const canReveal = Boolean(state.overview && state.overview.canRevealInFinder);

    const profHost = $('data-profiles-list');
    profHost.innerHTML = '';
    if (!state.profiles.length) {
      const empty = document.createElement('div');
      empty.className = 'empty-row';
      empty.textContent = t('data.profilesEmpty');
      profHost.appendChild(empty);
    } else {
      state.profiles.forEach((p) => {
        const row = document.createElement('div');
        row.className = 'data-row';
        const confirming = state.confirmDeleteProfile === p.name;

        const main = document.createElement('div');
        main.className = 'data-main';
        main.innerHTML =
          '<span class="data-name">' + escapeHtml(p.name) + '</span>' +
          '<span class="mono-tag">' + escapeHtml(p.sizeFormatted) + '</span>';

        const acts = document.createElement('div');
        acts.className = 'row-actions';

        if (canReveal && !confirming) {
          const revBtn = document.createElement('button');
          revBtn.type = 'button';
          revBtn.className = 'btn-ghost';
          revBtn.textContent = t('data.finder');
          revBtn.addEventListener('click', () => revealPath(p.homeDirectoryExists ? p.homeDirectory : p.path));
          acts.appendChild(revBtn);
        }

        const delBtn = document.createElement('button');
        delBtn.type = 'button';
        delBtn.className = 'btn-ghost ' + (confirming ? 'danger-confirm' : 'danger-act');
        delBtn.textContent = confirming ? t('data.confirm') : t('data.delete');
        delBtn.addEventListener('click', async () => {
          if (!confirming) {
            state.confirmDeleteProfile = p.name;
            renderDataTab();
            return;
          }
          delBtn.disabled = true;
          try {
            const updated = await api('/api/profiles/' + encodeURIComponent(p.name), { method: 'DELETE' });
            state.confirmDeleteProfile = null;
            state.profiles = updated.profiles || [];
            state.availableProfiles = state.profiles.map((item) => item.name);
            renderDataTab();
            syncUI();
            setStatus(t('status.profileDeleted', { name: p.name }));
          } catch (err) {
            setStatus(err.message, true);
            delBtn.disabled = false;
          }
        });
        acts.appendChild(delBtn);

        row.append(main, acts);
        profHost.appendChild(row);
      });
    }

    const cfg = state.configsData;
    const dot = $('cfg-dot');
    if (!cfg || cfg.freshness === 'not_cloned') dot.className = 'dot';
    else if (cfg.freshness === 'up_to_date') dot.className = 'dot green';
    else dot.className = 'dot amber';

    $('cfg-commit').textContent = (cfg && cfg.commitShortHash) ? cfg.commitShortHash : t('data.notCloned');
    const cfgFinderBtn = $('btn-cfg-finder');
    cfgFinderBtn.hidden = !(canReveal && cfg && cfg.isCloned && cfg.directory);
    cfgFinderBtn.onclick = () => cfg && revealPath(cfg.directory);

    const imgHost = $('data-images-list');
    imgHost.innerHTML = '';
    const imgData = state.imagesData;
    if (imgData && !imgData.supported) {
      const row = document.createElement('div');
      row.className = 'data-row';
      row.innerHTML =
        '<span class="data-name" style="font-weight:400;color:var(--fg-2)">' + escapeHtml(t('data.dockerNotice')) + '</span>' +
        '<div class="row-actions"><button type="button" class="btn-sec">' + escapeHtml(t('data.copy')) + '</button></div>';
      row.querySelector('button').addEventListener('click', () => copyText('docker images', 'status.copiedCmd'));
      imgHost.appendChild(row);
    } else {
      const images = (imgData && imgData.images) || [];
      if (!images.length) {
        const empty = document.createElement('div');
        empty.className = 'empty-row';
        empty.textContent = t('data.imagesEmpty');
        imgHost.appendChild(empty);
      } else {
        images.forEach((img) => {
          const row = document.createElement('div');
          row.className = 'data-row';
          const confirming = state.confirmDeleteImage === img.reference;

          const main = document.createElement('div');
          main.className = 'data-main';
          const platTags = (img.platforms || [])
            .map((pl) => '<span class="mono-tag">' + escapeHtml(pl) + '</span>')
            .join('');
          main.innerHTML =
            '<span class="data-name" style="font-family:var(--code);font-size:12px">' + escapeHtml(img.name + ':' + img.tag) + '</span>' +
            '<span class="mono-tag">' + escapeHtml(img.sizeFormatted) + '</span>' +
            platTags;

          const acts = document.createElement('div');
          acts.className = 'row-actions';
          const delBtn = document.createElement('button');
          delBtn.type = 'button';
          delBtn.className = 'btn-ghost ' + (confirming ? 'danger-confirm' : 'danger-act');
          delBtn.textContent = confirming ? t('data.confirm') : t('data.delete');
          delBtn.addEventListener('click', async () => {
            if (!confirming) {
              state.confirmDeleteImage = img.reference;
              renderDataTab();
              return;
            }
            delBtn.disabled = true;
            try {
              const updated = await api('/api/images', {
                method: 'DELETE',
                body: JSON.stringify({ reference: img.reference })
              });
              state.confirmDeleteImage = null;
              state.imagesData = updated;
              state.images = Array.isArray(updated && updated.images) ? updated.images : [];
              renderDataTab();
              if (state.popKind === 'base-image') refreshOpenPop();
              setStatus(t('status.imageDeleted'));
            } catch (err) {
              setStatus(err.message, true);
              delBtn.disabled = false;
            }
          });
          acts.appendChild(delBtn);

          row.append(main, acts);
          imgHost.appendChild(row);
        });
      }
    }
  }

  async function loadOverview() {
    try {
      state.overview = await api('/api/overview');
      if (Array.isArray(state.overview.terminals) && state.overview.terminals.length) {
        state.terminals = state.overview.terminals;
      }
      if (state.overview.selectedTerminal) {
        state.selectedTerminal = state.overview.selectedTerminal;
      }
      syncUI();
      renderDataTab();
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  async function loadWorkspaces() {
    try {
      state.workspaces = await api('/api/workspaces');
      syncUI();
      if (state.popKind === 'workspace') refreshOpenPop();
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  async function selectWorkspacePath(path, errBox) {
    if (errBox) errBox.hidden = true;
    try {
      const data = await api('/api/workspaces/select', {
        method: 'POST',
        body: JSON.stringify({ path })
      });
      state.workspaces = data;
      closePop();
      await Promise.all([loadOverview(), loadProject()]);
      pulseFlash(findWorkspaceRow(data.currentWorkspace) || $('primary-stage'));
      setStatus(t('status.switchedWs', { name: basename(data.currentWorkspace) }));
    } catch (err) {
      if (errBox) {
        errBox.textContent = err.message;
        errBox.hidden = false;
        positionPop();
      } else {
        setStatus(err.message, true);
      }
    }
  }

  async function pickWorkspaceFolder(errBox) {
    if (errBox) errBox.hidden = true;
    try {
      const prev = state.overview ? state.overview.workspacePath : null;
      const data = await api('/api/workspaces/pick', { method: 'POST' });
      state.workspaces = data;
      closePop();
      if (data.currentWorkspace !== prev) {
        await Promise.all([loadOverview(), loadProject()]);
        pulseFlash(findWorkspaceRow(data.currentWorkspace) || $('primary-stage'));
        setStatus(t('status.switchedWs', { name: basename(data.currentWorkspace) }));
      }
    } catch (err) {
      if (errBox && !$('pop').hidden) {
        errBox.textContent = err.message;
        errBox.hidden = false;
        positionPop();
      } else {
        setStatus(err.message, true);
      }
    }
  }

  async function loadProject() {
    try {
      const d = await api('/api/project');
      state.saved = cloneSettings(d.settings || {});
      state.draft = cloneSettings(d.settings || {});
      state.projectExists = Boolean(d.exists);
      state.projectSettingsPath = d.settingsPath || '.agentc/settings.json';
      state.projectIssues = Array.isArray(d.issues) ? d.issues : [];
      state.availableConfigs = d.availableConfigurations || [];
      state.availableProfiles = d.availableProfiles || [];

      document.querySelectorAll('.set-input.is-invalid').forEach((el) => el.classList.remove('is-invalid'));
      renderEnvRows(getDraftAgent().environment || {});
      syncUI();
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  async function loadProfiles() {
    try {
      const d = await api('/api/profiles');
      state.profiles = d.profiles || [];
      state.availableProfiles = state.profiles.map((p) => p.name);
      renderDataTab();
      syncUI();
      if (state.popKind === 'profile' && !$('pop').contains(document.activeElement)) {
        refreshOpenPop();
      }
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  async function loadConfigs() {
    try {
      const d = await api('/api/configs');
      state.configsData = d;
      state.configsLoaded = true;
      state.configItems = Array.isArray(d.configurations) ? d.configurations : [];
      if (d.availableConfigurations && d.availableConfigurations.length) {
        state.availableConfigs = d.availableConfigurations;
      }
      renderDataTab();
      syncUI();
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  async function triggerConfigsUpdate(btn) {
    const isBanner = btn === $('btn-banner-clone');
    if (btn) {
      btn.disabled = true;
      btn.textContent = t(isBanner ? 'home.downloading' : 'data.updating');
    }
    try {
      const d = await api('/api/configs/update', { method: 'POST' });
      state.configsData = d;
      state.configsLoaded = true;
      state.configItems = Array.isArray(d.configurations) ? d.configurations : [];
      if (d.availableConfigurations) state.availableConfigs = d.availableConfigurations;
      await Promise.all([loadOverview(), loadProject()]);
      renderDataTab();
      if (!isBanner) pulseFlash($('row-data-configs'));
      setStatus(t('status.configsUpdated'));
    } catch (err) {
      setStatus(err.message, true);
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = t(isBanner ? 'home.downloadPresets' : 'data.update');
      }
    }
  }

  function loadImages(silent = false) {
    return api('/api/images')
      .then((d) => {
        state.imagesData = d;
        state.images = Array.isArray(d && d.images) ? d.images : [];
        renderDataTab();
        if (state.popKind === 'base-image') refreshOpenPop();
      })
      .catch((err) => {
        if (!silent) setStatus(err.message, true);
      });
  }

  async function revealPath(path) {
    if (!path) return;
    try {
      await api('/api/reveal', {
        method: 'POST',
        body: JSON.stringify({ path })
      });
      setStatus(t('status.revealed'));
    } catch (err) {
      setStatus(err.message, true);
    }
  }

  async function refreshAll(announce = false) {
    loadImages(true);
    const tasks = [loadOverview(), loadWorkspaces(), loadProject(), loadConfigs(), loadProfiles(), loadSetupStatus(), loadProxyStatus()];
    if (state.activeView === 'monitor') tasks.push(loadMonitor());
    await Promise.all(tasks);
    if (announce) setStatus(t('status.refreshed'));
  }

  function applyStaticI18n() {
    document.documentElement.lang = state.lang === 'zh' ? 'zh-CN' : 'en';
    $('btn-lang').textContent = state.lang === 'zh' ? '中' : 'EN';
    document.querySelectorAll('[data-i18n]').forEach((el) => {
      el.textContent = t(el.dataset.i18n);
    });
    document.querySelectorAll('[data-i18n-placeholder]').forEach((el) => {
      el.placeholder = t(el.dataset.i18nPlaceholder);
    });
    document.querySelectorAll('[data-i18n-title]').forEach((el) => {
      el.title = t(el.dataset.i18nTitle);
    });
    document.querySelectorAll('[data-i18n-aria]').forEach((el) => {
      el.setAttribute('aria-label', t(el.dataset.i18nAria));
    });
  }

  function setLanguage(lang) {
    if (lang !== 'zh' && lang !== 'en') return;
    state.lang = lang;
    try { localStorage.setItem(LANG_STORAGE_KEY, lang); } catch {}
    $('workspaces-list').innerHTML = '';
    applyStaticI18n();
    syncUI();
    renderDataTab();
    renderFooterHint();
    if (state.activeView === 'monitor') renderMonitor();
    refreshOpenPop();
  }

  $('btn-back').addEventListener('click', () => {
    closePop();
    setView('agents');
  });
  $('btn-monitor').addEventListener('click', () => {
    closePop();
    setView(state.activeView === 'monitor' ? 'agents' : 'monitor');
  });
  $('btn-settings').addEventListener('click', () => {
    closePop();
    setView(state.activeView === 'settings' ? 'agents' : 'settings');
  });
  $('btn-mon-ws').addEventListener('click', (e) => {
    e.stopPropagation();
    openMonitorWsPop();
  });
  $('btn-mon-logs').addEventListener('click', () => openMonitorLogsDir());
  $('btn-mon-clear').addEventListener('click', () => clearMonitorLogs());
  document.querySelectorAll('#mon-windows .seg-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.monitorWindow = btn.dataset.win;
      loadMonitor();
    });
  });
  document.querySelectorAll('#mon-tabs .set-nav-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.monitorTab = btn.dataset.mtab;
      renderMonitor();
    });
  });
  $('btn-add-workspace').addEventListener('click', (e) => {
    e.stopPropagation();
    if (state.overview && state.overview.canPickFolder) {
      pickWorkspaceFolder();
    } else {
      openWorkspacePop($('btn-add-workspace'));
    }
  });
  $('btn-set-workspace').addEventListener('click', (e) => {
    e.stopPropagation();
    openWorkspacePop($('btn-set-workspace'));
  });
  $('btn-lang').addEventListener('click', () => setLanguage(state.lang === 'zh' ? 'en' : 'zh'));
  $('btn-refresh').addEventListener('click', () => refreshAll(true));
  window.addEventListener('agentc-refresh', () => refreshAll(false));

  $('btn-setup-prepare').addEventListener('click', () => triggerSetupPrepare());
  document.querySelectorAll('#seg-proxy-mode .seg-btn').forEach((btn) => {
    btn.addEventListener('click', () => selectProxyMode(btn.dataset.pmode));
  });
  $('btn-proxy-pick-file').addEventListener('click', () => pickProxyYAMLFile());
  $('btn-proxy-import').addEventListener('click', () => importProxySource());
  $('f-builtin-proxy-source').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      importProxySource();
    }
  });
  $('btn-proxy-node').addEventListener('click', (e) => {
    e.stopPropagation();
    openProxyNodePop();
  });
  $('btn-proxy-landing').addEventListener('click', (e) => {
    e.stopPropagation();
    openProxyLandingPop();
  });
  $('btn-proxy-test').addEventListener('click', () => testProxyConnectivity());
  $('btn-cfg-update').addEventListener('click', () => triggerConfigsUpdate($('btn-cfg-update')));

  $('btn-fix-issues').addEventListener('click', async () => {
    const btn = $('btn-fix-issues');
    btn.disabled = true;
    try {
      stripBrokenProjectPaths();
      syncUI();
      const ok = await commitProject({
        statusKey: 'status.issuesFixed',
        force: true
      });
      if (ok) {
        pulseFlash(state.projectIssues.length ? $('issues-banner') : $('primary-stage'));
      }
    } finally {
      btn.disabled = false;
    }
  });

  document.querySelectorAll('#set-tabs .set-nav-btn').forEach((btn) => {
    btn.addEventListener('click', () => setTab(btn.dataset.tab));
  });
  $('btn-toggle-expert').addEventListener('click', () => {
    state.showExpertSettings = !state.showExpertSettings;
    updateSettingsFilter();
  });
  $('set-search').addEventListener('input', updateSettingsFilter);

  document.addEventListener('keydown', (e) => {
    const mod = e.metaKey || e.ctrlKey;
    if (mod && !e.altKey && !e.shiftKey) {
      if (e.key === ',') {
        e.preventDefault();
        closePop();
        setView(state.activeView === 'settings' ? 'agents' : 'settings');
        return;
      }
      if (e.key.toLowerCase() === 'm') {
        e.preventDefault();
        closePop();
        setView(state.activeView === 'monitor' ? 'agents' : 'monitor');
        return;
      }
      if (e.key.toLowerCase() === 'k') {
        e.preventDefault();
        closePop();
        setView('settings');
        $('set-search').focus();
        $('set-search').select();
        return;
      }
      if (e.key.toLowerCase() === 'r') {
        e.preventDefault();
        refreshAll(true);
        return;
      }
    }

    if (e.key === 'Escape') {
      if (!$('pop').hidden) {
        e.preventDefault();
        closePop(true);
        return;
      }
      if (state.activeView === 'settings' && $('set-search').value !== '') {
        e.preventDefault();
        $('set-search').value = '';
        updateSettingsFilter();
        return;
      }
      if (state.confirmDeleteProfile || state.confirmDeleteImage) {
        e.preventDefault();
        state.confirmDeleteProfile = null;
        state.confirmDeleteImage = null;
        renderDataTab();
        return;
      }
      if (state.activeView === 'settings' || state.activeView === 'monitor') {
        e.preventDefault();
        setView('agents');
      }
    }
  });

  function init() {
    wireSettingsInputs();
    wireSettingsHints();
    applyStaticI18n();
    updateSettingsFilter();
    syncUI();
    loadImages(true);
    Promise.all([loadOverview(), loadWorkspaces(), loadProject(), loadConfigs(), loadProfiles(), loadSetupStatus(), loadProxyStatus()]);
  }
  init();
})();
</script>
</body>
</html>
"""#
}
