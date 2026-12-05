# AIUsage

English · [中文](README.zh-CN.md)

A macOS menu bar app that shows your Claude subscription quota (5-hour and 7-day windows) — and, optionally,
your Codex (ChatGPT plan) and OpenCode Go quotas and your DeepSeek balance and burn rate — together with **pace**: assuming you want to land at exactly 99% when the window resets, how much should be used by now,
how much actually is, whether you are ahead or behind, and when you would run out at the current rate.

```
5h 42% ▲9      ← 42% used, 9 points above the even-pace budget (red)
5h 42% ▼3      ← 3 points under budget (green)
5h 1% ○        ← window just started; too early to judge pace
5h 42% ●       ← within tolerance of budget (±5 for 5h, ±3 for 7d)
5h 0% ↺        ← window has reset, waiting for fresh data
5h ↺           ← no active window; your next message starts one
5h 42% ● ⧗     ← nothing has confirmed the numbers for 30 minutes
```

## Where the data comes from

| Source | Cost | Freshness |
|---|---|---|
| **Claude Code statusline hook** (default) | none | live while a session is running; refreshed every 60s when idle |
| **Query now** (↻ next to "Claude" in the menu; hover for the cost) | one tiny Haiku request, ~500 tokens ≈ $0.001 API-equivalent; covered by a Pro or Max subscription | instant |
| **OAuth query** (opt-in, off by default: Settings → Claude Code) | none | every 2–30 min depending on how recently you opened the menu, and on ↻ |

The first two use interfaces Claude Code exposes officially. The OAuth query reads Claude Code's sign-in token
from the Keychain and calls the undocumented endpoint behind Claude Code's `/usage` screen. It is the only source that
also sees usage from the Claude desktop app and claude.ai, but Anthropic's terms reserve Pro/Max sign-in tokens for
Claude Code and claude.ai, so it stays off unless you turn it on. No web scraping.
Details in [docs/data-contract.md](docs/data-contract.md).

Side effect of Query now: if no 5-hour window is currently active, the request starts a new one.

A **quota reset credit** zeroes usage but leaves the reset time alone, so the restored allowance has only
the rest of the window. AIUsage notices the drop, notifies (Settings → General → Notifications), drops any
re-pace checkpoint it invalidates, and rebases the even-pace line onto the credit — so the 7-day budget
paces the restored quota over the time that is actually left, instead of reading a saturated `▼85` for days.

**Re-pace from now** (7-day row, for Claude and Codex alike). Burnt 60% by Tuesday? The even-pace line will say ▲30 until Sunday,
which tells you nothing you can act on. Pressing the button treats what is used as spent and paces only
the remainder over the time left: the bar gains a dashed tick at the checkpoint and a faint one where the
original budget would be, and Budget / Delta / Projected, the menu bar marker and the notifications all
switch to the new line. It expires when the window resets; *Clear* removes it earlier.

## Updates

Packaged releases check for updates through [Sparkle](https://sparkle-project.org) using a
[signed update feed on GitHub Releases](https://github.com/CogFlux/aiusage/releases/latest/download/appcast.xml).
Toggle automatic checks or check manually in Settings → General.

## Settings

Gear icon in the menu → Settings window.

- **General**: language, layout (which providers the menu and the menu bar show, and in what order), which window
  the menu bar shows (5h / 7d), compact menu bar (just `42%`), launch at login, notifications (over pace, running
  out before the reset, 5-hour window reset) with a test button, update checks.
- **Claude Code**: hook status and install, whether the hook also prints a usage line into Claude Code's own
  status line (only when you had none of your own; toggles at the next refresh, no restart), `claude` path.

## Codex

Settings → Codex. Reads the 5-hour and weekly windows of your ChatGPT plan through the Codex CLI's own app server
(`codex app-server`, request `account/rateLimits/read`) on an adaptive cadence (every 2 minutes while you are
looking, at most 15 minutes apart when idle, and right after a window resets) and whenever the menu opens. It is a
usage lookup, not a model request: free, and it uses no quota. The windows are paced exactly like Claude's and
share its notification switches; the menu bar shows them in the same form, `5h 6% ●`. The plan and the date it is
paid through come from the claims of the ID token Codex keeps in `~/.codex/auth.json`; only those claims are read. Requires the Codex CLI, signed in
with a ChatGPT account (`codex login`). Details in [docs/data-contract.md](docs/data-contract.md).

Enable **Show API spend** in the Codex tab and enter an Admin API key with permission to read
the organization's usage and costs. The panel shows month-to-date organization spend in UTC,
matching the API Platform's monthly spend period. Use **View credit balance** to see the balance on the API Platform.
For Pro budget tracking, enter the amount actually granted this cycle in USD. The first grant is prorated.
The panel uses the Pro billing period from your Codex CLI sign-in for the budget and pace controls.
If the dates are stale after renewal, the next cycle is marked as estimated.
Use **Manual billing period** under **OpenAI API spend** to enter the actual start and end in your local time zone.
The app uses the saved dates during that period and returns to automatic detection when it ends or you clear it.
The key is stored in `~/Library/Application Support/AIUsage/openai-api.key` with owner-only permissions.
Refreshes follow the Codex cadence and only query the OpenAI costs endpoint.

## OpenCode Go

Settings → OpenCode Go. Paste the API key of your Go subscription (from the OpenCode console, the one OpenCode's
`/connect` takes) and the app reads the 5-hour, weekly and monthly limits from OpenCode's usage endpoint
(`opencode.ai/zen/go/v1/usage`, the one CodexBar reads) on the same adaptive cadence as Codex. Free: no model
requests. All three windows are paced like Claude's and share its notification switches; the menu bar shows the
5-hour or 7-day one, as chosen for Claude. The key is stored owner-only under `~/Library/Application Support/AIUsage/`
and is sent only to `opencode.ai`. The endpoint is undocumented and may change.

## Layout

Settings → General → Layout lists Claude, Codex, OpenCode Go and DeepSeek. For each: whether the menu shows it, whether the
menu bar shows it, and up / down to reorder. With more than one provider in the menu, a switcher across its top
shows each one's logo over a thin bar per window (5-hour, 7-day, month; DeepSeek's budget, or its balance), coloured
by pace, and below it the selected provider's block; the switcher and the menu bar both follow this order, left
to right. The logos come from [CodexBar](https://github.com/steipete/CodexBar) (MIT). With more than one provider in the menu bar the items are joined by ` · `, e.g.
`5h 42% ▲9 · 5h 6% ● · ¥42`, with no provider labels — the order tells them apart. The others appear once they
are turned on in their own tabs.

## Usage chart

The chart button in a provider's header opens a chart of used percentage over time inside its block: one window
from its start to its reset, against the dashed even-pace line, with ‹ › to page back through earlier windows (a
week of 5-hour windows, five weeks of 7-day ones, two months of monthly ones). The sources report only current
numbers, so the history starts when this version first runs; it is kept in
`~/Library/Application Support/AIUsage/history-<provider>.json`. Stretches with no readings (the Mac asleep,
nothing polling) are drawn dotted. DeepSeek's chart is its balance over the last 30 days.

## DeepSeek

Settings → DeepSeek. Paste an API key and the app polls the free balance endpoint every 5 minutes, derives
today's / this month's spend and a per-day burn rate from balance changes, and estimates when the balance runs
out. Set a monthly budget to pace the month exactly like a Claude window (markers, notifications, menu bar
`42% ▲6`). The key is stored owner-only under `~/Library/Application Support/AIUsage/` and is sent only to
`api.deepseek.com/user/balance`.

## Sync

Settings → Sync (off by default). Uploads the Claude and Codex windows to a usage-mcp server, which shows them next to other balances and subscriptions
and hands them to AI assistants over MCP. Needs the server address and a device token created on the server.
Only changed numbers are sent (at most once a minute), plus a heartbeat every 15 minutes; the token is stored
owner-only and sent only to that server. Details in [docs/data-contract.md](docs/data-contract.md) §6.

## Language

The UI defaults to English. The menu offers English / 中文 / System (Chinese when the system's preferred
language starts with `zh`). All strings live in the `Strings` table in `Sources/AIUsage/Localization.swift`,
one entry per language; a missing key is a compile error. `AIUsageCore` contains no user-facing text.

## Install

Download `AIUsage.zip` from the [latest release](https://github.com/CogFlux/aiusage/releases/latest) (universal,
macOS 14+) and move `AIUsage.app` to Applications. The build is not yet signed, so on first launch macOS blocks it:
open **System Settings → Privacy & Security → Open Anyway**, or run
`xattr -dr com.apple.quarantine /Applications/AIUsage.app`.

## Build and run

Requires macOS 14+ and a Swift toolchain (the one bundled with Command Line Tools is enough; Xcode is not needed).

```bash
swift run AIUsageCoreChecks   # run the checks
scripts/build-app.sh          # → build/AIUsage.app (add --universal for arm64 + x86_64)
scripts/release.sh 0.1.0      # tag, build universal, zip, GitHub release
open build/AIUsage.app
```

After the first launch, click **Install** in the menu to set up the hook, or from the command line:

```bash
hook/install.sh               # install / update
hook/install.sh --uninstall   # remove and restore the previous statusLine
```

Installing backs up `~/.claude/settings.json` (`settings.json.aiusage-backup-<timestamp>`). A previously
configured status line command is saved to `~/Library/Application Support/AIUsage/chain-command` and keeps running.

## Layout

```
Sources/AIUsageCore/     Pure logic, no UI dependencies: models, pace math, both parsers, text formatting (the portable part)
Sources/AIUsage/         Menu bar app: file watching, claude -p probe, hook installer, string tables, SwiftUI views
Sources/AIUsage/Resources/aiusage-statusline.sh   The hook script itself
Tests/AIUsageCoreChecks/ Checks (a standalone executable, since Command Line Tools ship no XCTest)
hook/install.sh          Command-line hook installer
scripts/build-app.sh     Builds the .app bundle
docs/data-contract.md    Data format and algorithm spec
```

## License

MIT — see [LICENSE](LICENSE).

## Roadmap

- [x] Claude: passive statusline + active `claude -p`
- [x] In-app updates (Sparkle)
- [ ] Show 5h and 7d side by side in the menu bar
- [x] DeepSeek balance, burn rate and monthly budget pace
- [x] Customizable popover: choose which provider blocks are shown and in what order (e.g. Claude only, or DeepSeek above Claude)
- [x] Codex
- [x] OpenCode Go
- [x] Usage-over-time chart
- [ ] Other providers (Cursor …)
- [x] Launch at login, notifications (over pace / running out / window reset)
