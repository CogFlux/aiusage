import AIUsageCore
import SwiftUI

@main
struct AIUsageApp: App {
    @StateObject private var store: UsageStore
    @StateObject private var deepseek: DeepSeekStore
    @StateObject private var codex: CodexStore
    @StateObject private var openAIAPICredits: OpenAIAPICreditsStore
    @StateObject private var opencodeGo: OpenCodeGoStore
    @StateObject private var antigravity: AntigravityStore
    @StateObject private var geminiApp: GeminiAppStore
    @StateObject private var updater: Updater
    @StateObject private var sync: SyncStore

    init() {
        // Debug entry point: `AIUsage --probe` runs one active query, prints the
        // snapshot as JSON, and exits without touching the menu bar.
        if CommandLine.arguments.contains("--probe") {
            Self.runProbeAndExit()
        }
        // Same for Codex: `AIUsage --codex-probe` reads its quota once (free) and prints it.
        if CommandLine.arguments.contains("--codex-probe") {
            Self.runCodexProbeAndExit()
        }
        // Same for Google AI (Antigravity): `AIUsage --google-probe` reads local Antigravity quota once (free).
        if CommandLine.arguments.contains("--google-probe") {
            Self.runGoogleProbeAndExit()
        }
        // No Dock icon. The .app also sets LSUIElement, but this makes the bare
        // `swift run` binary behave the same way.
        NSApplication.shared.setActivationPolicy(.accessory)

        let notifier = Notifier()
        let store = UsageStore(notifier: notifier)
        _store = StateObject(wrappedValue: store)
        let deepseek = DeepSeekStore(notifier: notifier, strings: { store.strings }, locale: { store.locale })
        _deepseek = StateObject(wrappedValue: deepseek)
        let codex = CodexStore(notifier: notifier, strings: { store.strings }, locale: { store.locale })
        _codex = StateObject(wrappedValue: codex)
        let openAIAPICredits = OpenAIAPICreditsStore(codex: codex)
        _openAIAPICredits = StateObject(wrappedValue: openAIAPICredits)
        let opencodeGo = OpenCodeGoStore(notifier: notifier, strings: { store.strings }, locale: { store.locale })
        _opencodeGo = StateObject(wrappedValue: opencodeGo)
        let antigravity = AntigravityStore(notifier: notifier, strings: { store.strings }, locale: { store.locale })
        _antigravity = StateObject(wrappedValue: antigravity)
        let geminiApp = GeminiAppStore(notifier: notifier, strings: { store.strings }, locale: { store.locale })
        _geminiApp = StateObject(wrappedValue: geminiApp)
        let updater = Updater()
        _updater = StateObject(wrappedValue: updater)
        let sync = SyncStore(store: store, codex: codex)
        _sync = StateObject(wrappedValue: sync)
        SettingsPresenter.configure(onOpen: { store.refreshNotificationStatus() }) { tab in
            SettingsView(tab: tab)
                .environmentObject(store)
                .environmentObject(deepseek)
                .environmentObject(codex)
                .environmentObject(openAIAPICredits)
                .environmentObject(opencodeGo)
                .environmentObject(antigravity)
                .environmentObject(geminiApp)
                .environmentObject(updater)
                .environmentObject(sync)
        }
    }

    /// The chosen providers left to right, in the order set in Settings → General → Layout.
    private var menuBarTitle: String {
        ProviderLayout.joinMenuBar(store.layout.menuBar(enabled: enabledProviders).map { provider in
            switch provider {
            case .claude:
                return store.menuBarTitle
            case .codex:
                guard codex.enabled else { return "GPT API" }
                return codex.menuBarTitle(kind: store.menuBarKind, compact: store.compactMenuBar)
            case .deepseek:
                return deepseek.menuBarTitle(compact: store.compactMenuBar)
            case .opencodego:
                return opencodeGo.menuBarTitle(kind: store.menuBarKind, compact: store.compactMenuBar)
            case .googleAI:
                return googleAIMenuBarTitle
            }
        })
    }

    private var googleAIMenuBarTitle: String {
        let kind = store.menuBarKind
        let compact = store.compactMenuBar
        if antigravity.enabled && geminiApp.enabled {
            let agPace = antigravity.representativePace(for: kind)
            let gmPace = geminiApp.pace(for: kind)
            if let agPace, let gmPace {
                return gmPace.usedPercent > agPace.usedPercent
                    ? geminiApp.menuBarTitle(kind: kind, compact: compact)
                    : antigravity.menuBarTitle(kind: kind, compact: compact)
            }
            if gmPace != nil && agPace == nil {
                return geminiApp.menuBarTitle(kind: kind, compact: compact)
            }
            return antigravity.menuBarTitle(kind: kind, compact: compact)
        }
        if antigravity.enabled { return antigravity.menuBarTitle(kind: kind, compact: compact) }
        return geminiApp.menuBarTitle(kind: kind, compact: compact)
    }

    private var enabledProviders: Set<Provider> {
        var set: Set<Provider> = store.enabled ? [.claude] : []
        if codex.enabled || openAIAPICredits.enabled { set.insert(.codex) }
        if deepseek.enabled { set.insert(.deepseek) }
        if opencodeGo.enabled { set.insert(.opencodego) }
        if antigravity.enabled || geminiApp.enabled { set.insert(.googleAI) }
        return set
    }

    private static func runProbeAndExit() -> Never {
        let override = UserDefaults.standard.string(forKey: "claudePath") ?? ""
        guard let path = ClaudeProbe.resolveClaudePath(override: override) else {
            FileHandle.standardError.write(Data("claude not found\n".utf8))
            exit(2)
        }
        let done = DispatchSemaphore(value: 0)
        var exitCode: Int32 = 0
        Task.detached {
            defer { done.signal() }
            do {
                let snap = try await ClaudeProbe.run(claudePath: path, extraEnv: HookInstaller.settingsEnv())
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(snap), as: UTF8.self))
                for kind in WindowKind.claudeKinds {
                    if let w = snap.window(kind) {
                        let pace = PaceCalculator.compute(window: w, now: Date())
                        print(UsageFormatter.menuBarTitle(kind: kind, pace: pace, stale: false),
                              "budget \(UsageFormatter.percent(pace.budgetPercent))",
                              "delta \(UsageFormatter.signed(pace.deltaPercent))",
                              pace.projectedPercent.map { "projected \(UsageFormatter.percent($0))" } ?? "")
                    }
                }
            } catch {
                FileHandle.standardError.write(Data("probe failed: \(error.localizedDescription)\n".utf8))
                exitCode = 1
            }
        }
        done.wait()
        exit(exitCode)
    }

    private static func runCodexProbeAndExit() -> Never {
        let override = UserDefaults.standard.string(forKey: "codexPath") ?? ""
        guard let path = CodexProbe.resolveCodexPath(override: override) else {
            FileHandle.standardError.write(Data("codex not found\n".utf8))
            exit(2)
        }
        let done = DispatchSemaphore(value: 0)
        var exitCode: Int32 = 0
        Task.detached {
            defer { done.signal() }
            do {
                let usage = try await CodexProbe.run(codexPath: path)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(usage), as: UTF8.self))
                for window in usage.windows {
                    let pace = PaceCalculator.compute(window: window, now: Date())
                    print("CX", UsageFormatter.menuBarTitle(kind: window.kind, pace: pace, stale: false))
                }
            } catch {
                FileHandle.standardError.write(Data("codex probe failed: \(error.localizedDescription)\n".utf8))
                exitCode = 1
            }
        }
        done.wait()
        exit(exitCode)
    }

    private static func runGoogleProbeAndExit() -> Never {
        let override = UserDefaults.standard.string(forKey: "antigravityAgyPath") ?? ""
        let agyPath = AntigravityProbe.resolveAgyPath(override: override)
        let done = DispatchSemaphore(value: 0)
        var exitCode: Int32 = 0
        Task.detached {
            defer { done.signal() }
            do {
                let usage = try await AntigravityProbe.fetch(agyPath: agyPath)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(usage), as: UTF8.self))
                for group in usage.groups {
                    for window in group.windows {
                        let pace = PaceCalculator.compute(window: window, now: Date())
                        print("AG", group.title, UsageFormatter.menuBarTitle(kind: window.kind, pace: pace, stale: false))
                    }
                }
            } catch {
                FileHandle.standardError.write(Data("google probe failed: \(error.localizedDescription)\n".utf8))
                exitCode = 1
            }
        }
        done.wait()
        exit(exitCode)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environmentObject(store)
                .environmentObject(deepseek)
                .environmentObject(codex)
                .environmentObject(openAIAPICredits)
                .environmentObject(opencodeGo)
                .environmentObject(antigravity)
                .environmentObject(geminiApp)
                .environmentObject(updater)
        } label: {
            // With every provider off there is nothing to show, but the item must stay clickable.
            Text(menuBarTitle.isEmpty ? "AIUsage" : menuBarTitle)
                .monospacedDigit()
        }
        .menuBarExtraStyle(.window)
    }
}
