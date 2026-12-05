# AIUsage

[English](README.md) · 中文

macOS 菜单栏里显示 Claude 订阅额度（5 小时 / 7 天窗口），可选加上 Codex（ChatGPT 套餐）和 OpenCode Go 额度、DeepSeek 余额与燃烧率，以及 **pace**：按"窗口结束时恰好用到 99%"
的均速折算，现在应该用到多少、实际用了多少、超了还是省了、照这个速度什么时候用完。

```
5h 42% ▲9      ← 已用 42%，比均速预算多 9 个点（红）
5h 42% ▼3      ← 比预算少 3 个点（绿）
5h 1% ○        ← 窗口刚开始，暂不判定 pace
5h 42% ●       ← 在容差以内（5h ±5，7d ±3）
5h 0% ↺        ← 窗口已重置，等下一次数据
5h ↺           ← 当前没有活跃窗口，下一条消息会开启新窗口
5h 42% ● ⧗     ← 数据已 30 分钟未经确认
```

## 数据从哪来

| 来源 | 成本 | 时效 |
|---|---|---|
| **Claude Code statusline 钩子**（默认） | 0 | 有会话在跑时实时；空闲时每 60s 刷一次 |
| **主动查询**（菜单里 "Claude" 右侧的 ↻，悬停可看成本说明） | 一次极小的 Haiku 请求，约 500 tokens ≈ $0.001 API 等价；Pro / Max 套餐内不另收费 | 即时 |
| **OAuth 查询**（可选，默认关闭：设置 → Claude Code） | 0 | 视最近打开菜单的时间每 2–30 分钟一次，点 ↻ 时也会查 |

前两条走 Claude Code 官方暴露的接口。OAuth 查询从钥匙串读取 Claude Code 的登录令牌，请求 Claude Code `/usage` 页面背后那个没有官方文档的接口；只有它能看到桌面端和 claude.ai 上的用量，但 Anthropic 条款规定 Pro / Max 的登录令牌只能用于 Claude Code 和 claude.ai，所以默认关闭、由你决定是否开启。不抓网页。细节见 [docs/data-contract.md](docs/data-contract.md)。

主动查询的副作用：如果当前没有活跃的 5h 窗口，它会开启一个新窗口。

**额度重置券**会把用量清零，但不改变重置时间，所以恢复的额度只有窗口剩下的时间可用。AIUsage 会识别这次下降、
发出通知（设置 → 通用 → 通知），清掉因此失效的 re-pace 检查点，并把默认的平均线本身改为从用券那一刻起算——
于是 7d 预算是把恢复的额度匀到真正剩下的时间里，而不是接下来好几天都显示一个饱和的 `▼85`。

**从现在开始平均**（7d 行，Claude 和 Codex 都有）。周二就用掉了 60%？平均线会一直显示 ▲30 直到周日，这个数字已经无法指导任何行动。
按下按钮后，已用的部分视为沉没，只把余量平均分到剩余时间：进度条上多出一条虚线刻度（检查点）和一条淡刻度
（原预算线的位置），预算 / 差值 / 预计、菜单栏标记和通知都切换到新的线。窗口重置时自动失效，也可以用「清除」提前取消。

## 更新

打包发布的版本通过 [Sparkle](https://sparkle-project.org) 检查
[GitHub Releases 上的签名更新清单](https://github.com/CogFlux/aiusage/releases/latest/download/appcast.xml)。
在 设置 → 通用 里可开关自动检查或手动检查。

## 设置

菜单里的齿轮 → 设置窗口。

- **通用**：语言、显示内容与顺序（主界面和菜单栏分别显示哪些服务、按什么顺序）、菜单栏显示哪个窗口（5h / 7d）、
  精简菜单栏（只显示 `42%`）、登录时启动、通知（超速 / 重置前用尽 / 5 小时窗口重置，附测试按钮）、更新检查。
- **Claude Code**：钩子状态与安装、是否让钩子同时在 Claude Code 自己的状态栏打印一行用量（仅在你原本没有状态栏时；下次刷新生效，无需重启）、`claude` 路径。

## Codex

设置 → Codex。通过 Codex CLI 自带的 app server（`codex app-server`，请求 `account/rateLimits/read`）读取 ChatGPT
套餐的 5 小时和每周窗口，查询间隔自适应（刚看过时每 2 分钟，闲置时最长 15 分钟，窗口重置后立即查询），打开菜单时也会刷新。这是用量查询而不是模型请求：免费，不消耗额度。
两个窗口的 pace 算法与 Claude 完全相同，并共用同一组通知开关；菜单栏显示格式与 Claude 相同（`5h 6% ●`）。套餐和付费到期日
来自 Codex 保存在 `~/.codex/auth.json` 里的 ID token 声明，只读取这几项声明。需要安装 Codex CLI
并用 ChatGPT 账户登录（`codex login`）。细节见 [docs/data-contract.md](docs/data-contract.md)。

在 Codex 设置里开启 **显示 API 支出**，填入有组织用量与支出读取权限的 Admin API 密钥。
面板按 UTC 自然月显示组织累计支出，与 API 官网的月度支出采用同一时间范围。点 **查看官网余额** 可到官网查余额。
要跟踪 Pro 周期预算和配速，填写本期实际获赠金额（美元）。首期按剩余时间折算。
App 从 Codex CLI 登录读取 Pro 的账单周期。续费后如果登录信息尚未更新，下一期会标为预计。
也可以在 **OpenAI API 支出 → 手动账期** 按本机时区填写实际起止时间。账期结束或清除后，App 会恢复自动检测。
密钥保存在 `~/Library/Application Support/AIUsage/openai-api.key`，仅本用户可读写。
刷新频率与 Codex 相同，只调用 OpenAI 的支出查询接口。

## 显示内容与顺序

设置 → 通用 → 显示内容与顺序 列出 Claude、Codex、OpenCode Go、DeepSeek。每一项可以分别勾选是否在主界面（菜单）显示、是否在菜单栏显示，
并用上 / 下箭头调整顺序。主界面显示多个服务时，顶部有一排切换按钮：每个服务的图标下面是各窗口（5 小时、7 天、每月；DeepSeek 为预算或余额）各一条细进度条，颜色表示 pace，下面显示选中服务的详情。切换栏和菜单栏都按这个顺序从左到右排列。图标来自 [CodexBar](https://github.com/steipete/CodexBar)（MIT）。菜单栏显示多个服务时用 ` · ` 分隔，
例如 `5h 42% ▲9 · 5h 6% ● · ¥42`，不带服务名前缀，靠顺序区分。其他服务要先在各自的页里打开才会出现。

## OpenCode Go

设置 → OpenCode Go。填入 Go 订阅的 API key（OpenCode 控制台里的那个，也就是 OpenCode 的 `/connect` 要的 key）后，App 从
OpenCode 的用量接口（`opencode.ai/zen/go/v1/usage`，CodexBar 读的那个）读取 5 小时、每周和每月额度，查询间隔与 Codex 相同。
免费，不发送模型请求。三个窗口的 pace 算法与 Claude 相同，并共用同一组通知开关；菜单栏显示 5 小时或 7 天窗口，跟 Claude
的选择一致。key 以仅本人可读的权限保存在 `~/Library/Application Support/AIUsage/` 下，只会发送给 `opencode.ai`。
该接口没有官方文档，可能会变。

## 用量图表

点服务商标题栏里的图表按钮，会在该区块里展开一张用量随时间变化的折线图：横轴是一个窗口从开始到重置，
虚线是匀速配速线，用 ‹ › 可以往回翻看之前的窗口（5 小时窗口保留一周，7 天窗口保留五周，月度窗口保留两个月）。
各数据源只报告当前数值，所以历史从这个版本第一次运行时开始记录，保存在
`~/Library/Application Support/AIUsage/history-<provider>.json`。没有读数的时段（Mac 睡眠、没有轮询）画成点线。
DeepSeek 的图是最近 30 天的余额。

## DeepSeek

设置 → DeepSeek。填入 API key 后，App 每 5 分钟查询一次免费的余额接口，从余额变化推算今日 / 本月花费和每天燃烧率，
并估算余额用尽日期。设置月预算后，本月会像 Claude 窗口一样做 pace（标记、通知、菜单栏 `42% ▲6`）。
key 以仅本用户可读的权限保存在 `~/Library/Application Support/AIUsage/`，只会发送到 `api.deepseek.com/user/balance`。

## 同步

设置 → 同步（默认关闭）。把 Claude 和 Codex 的窗口上传到 usage-mcp 服务器，在那里和其他余额、
订阅一起显示，并通过 MCP 提供给 AI 助手。需要填写服务器地址和在服务器上生成的设备令牌。只在数值变化时上传（最多每分钟一次），
另外每 15 分钟发一次心跳；令牌以仅本人可读的权限保存，只发送给该服务器。详见 [docs/data-contract.md](docs/data-contract.md) §6。

## 语言

界面默认英文；菜单底部可切换 English / 中文 / 跟随系统（系统首选语言以 `zh` 开头时用中文）。
所有文案集中在 `Sources/AIUsage/Localization.swift` 的 `Strings` 表里，两种语言各一份，少一个 key 编译不过。
`AIUsageCore` 本身不含任何语言相关文案。

## 安装

从 [最新 release](https://github.com/CogFlux/aiusage/releases/latest) 下载 `AIUsage.zip`（universal，macOS 14+），
把 `AIUsage.app` 拖进"应用程序"。目前未签名，首次打开会被 macOS 拦截：去 **系统设置 → 隐私与安全性 → 仍要打开**，
或执行 `xattr -dr com.apple.quarantine /Applications/AIUsage.app`。

## 构建与运行

需要 macOS 14+ 和 Swift 工具链（Command Line Tools 自带的就够，不需要 Xcode）。

```bash
swift run AIUsageCoreChecks   # 跑测试
scripts/build-app.sh          # → build/AIUsage.app（加 --universal 出 arm64 + x86_64）
scripts/release.sh 0.1.0      # 打 tag、universal 构建、zip、GitHub release
open build/AIUsage.app
```

首次运行后在菜单里点"安装"装钩子，或者命令行：

```bash
hook/install.sh               # 安装 / 更新
hook/install.sh --uninstall   # 卸载并还原原有 statusLine
```

安装会备份 `~/.claude/settings.json`（`settings.json.aiusage-backup-<时间>`），原有的 statusline 命令会保存到
`~/Library/Application Support/AIUsage/chain-command` 并继续执行。

## 结构

```
Sources/AIUsageCore/     纯逻辑，无 UI 依赖：模型、pace 算法、两个解析器、文本格式化（可移植部分）
Sources/AIUsage/         菜单栏 App：文件监听、claude -p 探测、钩子安装、语言表、SwiftUI 视图
Sources/AIUsage/Resources/aiusage-statusline.sh   钩子脚本本体
Tests/AIUsageCoreChecks/ 测试（独立可执行，因 CLT 没有 XCTest）
hook/install.sh          钩子的命令行安装器
scripts/build-app.sh     打 .app 包
docs/data-contract.md    数据格式与算法规范
```

## 许可证

MIT，见 [LICENSE](LICENSE)。

## 路线

- [x] Claude：statusline 被动 + `claude -p` 主动
- [x] 应用内更新（Sparkle）
- [ ] 菜单栏同时显示 5h 和 7d
- [x] DeepSeek 余额、燃烧率与月预算 pace
- [x] 可自定义的展开面板：选择显示哪些 provider 区块及其顺序（如只显示 Claude，或把 DeepSeek 放在 Claude 上面）
- [x] Codex
- [x] OpenCode Go
- [x] 用量随时间变化的图表
- [ ] 其他 provider（Cursor …）
- [x] 开机自启、通知（超速 / 即将用尽 / 窗口重置）
