import AIUsageCore
import SwiftUI

struct OpenAIAPICreditsSettings: View {
    @EnvironmentObject private var store: UsageStore
    @EnvironmentObject private var credits: OpenAIAPICreditsStore

    private var s: Strings { store.strings }

    var body: some View {
        Section {
            Toggle(isOn: $credits.enabled) {
                Text(s.openAIAPICreditsEnable)
                Text(s.openAIAPICreditsHint)
            }
            if credits.enabled {
                HStack {
                    SecureField(s.openAIAPIAdminKey, text: $credits.apiKeyDraft,
                                prompt: Text(credits.hasAPIKey ? "••••••••" : "sk-admin-…"))
                        .onSubmit(credits.saveKey)
                    Button(s.deepseekSave, action: credits.saveKey)
                        .disabled(credits.apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if credits.hasAPIKey {
                        Button(s.openAIAPIRemoveKey, action: credits.removeKey)
                    }
                }
                Text(s.openAIAPIKeyHint).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                billingSummary
                HStack {
                    Link(s.openAIAPICreateKey, destination: OpenAIAPICreditsStore.adminKeysURL)
                    Spacer()
                    Link(s.openAIAPICreditGrants, destination: OpenAIAPICreditsStore.creditGrantsURL)
                }
                manualSettings
                if let issue = credits.issue {
                    Text(s.openAIAPIIssue(issue)).font(.caption).foregroundStyle(.red)
                }
            }
        } header: {
            Text(s.openAIAPICreditsTitle)
        }
    }

    private var billingSummary: some View {
        Group {
            if let cycle = credits.billingCycle {
                let label = switch cycle.source {
                case .estimated: s.openAIAPIEstimatedRenewal
                case .subscription: s.openAIAPISubscriptionRenewal
                case .manual: s.openAIAPIManualPeriodEnd
                }
                LabeledContent(label,
                               value: cycle.period.end.formatted(.dateTime.month(.abbreviated).day().locale(store.locale)))
            } else if credits.effectiveAllowance > 0 {
                Text(s.openAIAPICycleUnavailable).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if credits.effectiveAllowance > 0 {
                LabeledContent(credits.manualAllowance > 0 ? s.openAIAPIAllowance : s.openAIAPIEstimatedAllowance,
                               value: credits.effectiveAllowance.formatted(.currency(code: "USD").locale(store.locale)))
                if credits.manualAllowance > 0, credits.estimatedAllowance != nil {
                    Button(s.openAIAPIUseEstimatedAllowance) { credits.manualAllowance = 0 }
                }
            }
        }
    }

    private var manualSettings: some View {
        DisclosureGroup(s.openAIAPIManualSettings) {
            TextField(s.openAIAPIAllowance, value: $credits.manualAllowance, format: .number.locale(store.locale))
            manualPeriodSettings
            DisclosureGroup(s.openAIAPIWebsiteReading) {
                TextField(s.openAIAPIGrantTotal, value: $credits.grantTotalDraft, format: .number.locale(store.locale))
                TextField(s.openAIAPIGrantUsed, value: $credits.grantUsedDraft, format: .number.locale(store.locale))
                HStack {
                    Button(s.openAIAPIRecordGrants, action: credits.recordGrantSnapshot)
                        .disabled(credits.grantTotalDraft <= 0 || credits.grantUsedDraft < 0
                                  || credits.grantUsedDraft > credits.grantTotalDraft)
                    if credits.grantSnapshot != nil {
                        Button(s.openAIAPIClearGrants, action: credits.clearGrantSnapshot)
                    }
                }
            }
        }
        .environment(\.locale, store.locale)
    }

    private var manualPeriodSettings: some View {
        DisclosureGroup {
            Text(s.openAIAPIManualPeriodHint).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DatePicker(s.openAIAPIManualPeriodStart, selection: $credits.manualStartDraft,
                       displayedComponents: [.date, .hourAndMinute])
            DatePicker(s.openAIAPIManualPeriodEnd, selection: $credits.manualEndDraft,
                       displayedComponents: [.date, .hourAndMinute])
            HStack {
                Button(s.deepseekSave, action: credits.saveManualPeriod)
                    .disabled(!credits.canSaveManualPeriod)
                if credits.manualPeriod != nil {
                    Button(s.openAIAPIManualPeriodClear, action: credits.clearManualPeriod)
                }
            }
        } label: {
            if credits.manualPeriod != nil {
                LabeledContent(s.openAIAPIManualPeriod, value: credits.billingCycle?.source == .manual
                               ? s.openAIAPIManualPeriodActive : s.openAIAPIManualPeriodInactive)
            } else {
                Text(s.openAIAPIManualPeriod)
            }
        }
    }
}

struct OpenAIAPICreditsRow: View {
    @EnvironmentObject private var store: UsageStore
    @EnvironmentObject private var credits: OpenAIAPICreditsStore

    private var s: Strings { store.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(s.openAIAPICreditsTitle).font(.headline)
                Spacer()
                if credits.isRefreshing {
                    ProgressView().controlSize(.small)
                } else if let updatedAt = credits.updatedAt {
                    let timestamp = updatedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(store.locale))
                    Text(store.readingAge(updatedAt, relativeTo: credits.now))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(s.openAIAPIUpdated(timestamp))
                }
                if credits.budgetWindow != nil {
                    ChartToggle(isShown: $store.showsOpenAIAPIChart)
                        .accessibilityLabel(s.openAIAPICycleTitle + " · " + s.chartToggle)
                }
                Button(action: credits.refresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(s.codexRefresh)
                .help(s.codexRefresh)
                .disabled(credits.isRefreshing || !credits.hasAPIKey)
            }
            HStack(spacing: 8) {
                if let monthSpend = credits.monthSpend {
                    Text(s.openAIAPIMonthSpend(money(monthSpend))).monospacedDigit()
                }
                Spacer()
                Link(s.openAIAPICreditGrants, destination: OpenAIAPICreditsStore.creditGrantsURL)
            }
            .font(.caption)
            if let snapshot = credits.grantSnapshot {
                let timestamp = snapshot.observedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(store.locale))
                Text(s.openAIAPIGrantProgress(money(snapshot.used), money(snapshot.total)))
                    .font(.caption).monospacedDigit()
                Text(s.openAIAPIGrantReading(timestamp, money(snapshot.remaining)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let spend = credits.spend, let window = credits.budgetWindow {
                let source = credits.billingCycle?.source
                if store.showsOpenAIAPIChart, let cycle = credits.cycle {
                    let points = credits.spendingPoints
                    if !points.isEmpty {
                        UsageWindowPlot(kind: .month, start: cycle.start, end: cycle.end,
                                        segments: [.init(points: points, measured: true)],
                                        checkpoint: credits.pace?.checkpoint, now: credits.now, showsOverage: true)
                            .padding(10)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                HStack(spacing: 8) {
                    let format = credits.manualAllowance > 0 ? s.openAIAPISpend : s.openAIAPIEstimatedSpend
                    Text(format(money(spend), money(credits.effectiveAllowance))).monospacedDigit()
                    Spacer()
                    if let period = credits.spendPeriod {
                        Text(s.openAIAPICostPeriod(periodText(period, template: "MMMd")))
                            .foregroundStyle(.secondary)
                            .help(s.openAIAPICostPeriod(periodText(period, template: "yMMMdHm")))
                    }
                }
                .font(.caption)
                WindowRow(kind: .month, window: window, pace: credits.pace, idle: false,
                          now: credits.now, strings: s, locale: store.locale,
                          repace: .init(available: credits.canRepace, automatic: false,
                                        start: credits.repaceFromNow, clear: credits.clearCheckpoint),
                          resetLabel: source == .estimated ? s.openAIAPIEstimatedReset : nil,
                          title: source == .manual ? s.openAIAPIManualCycleTitle : s.openAIAPICycleTitle)
            }
            if let issue = credits.issue {
                Text(s.openAIAPIIssue(issue)).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !credits.hasAPIKey {
                Text(s.openAIAPISetup).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if credits.monthSpend == nil || (credits.effectiveAllowance > 0 && credits.cycle != nil && credits.spend == nil) {
                Text(s.waitingForData).font(.caption).foregroundStyle(.secondary)
            } else if credits.effectiveAllowance > 0 && credits.cycle == nil {
                Text(s.openAIAPICycleSetup).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func money(_ value: Decimal) -> String {
        value.formatted(.currency(code: "USD").locale(store.locale))
    }

    private func periodText(_ period: DateInterval, template: String) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = store.locale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateTemplate = template
        return formatter.string(from: period.start, to: period.end)
    }
}
