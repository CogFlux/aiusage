import AIUsageCore
import Foundation

enum CodexChecks {
    // Verbatim from a real `codex app-server` (0.160.0) exchange; ids shortened.
    static let readResponse = """
    {"id":2,"result":{"ordinaryUsageAllowed":true,"rateLimits":{"limitId":"codex","limitName":null,"normalModelSlug":null,"primary":{"usedPercent":6,"windowDurationMins":300,"resetsAt":1791208730},"secondary":{"usedPercent":12,"windowDurationMins":10080,"resetsAt":1791699338},"credits":{"hasCredits":false,"unlimited":false,"balance":"0"},"individualLimit":null,"spendControlReached":false,"planType":"plus","rateLimitReachedType":null},"rateLimitsByLimitId":{"codex":{"limitId":"codex","limitName":null,"normalModelSlug":null,"primary":{"usedPercent":6,"windowDurationMins":300,"resetsAt":1791208730},"secondary":{"usedPercent":12,"windowDurationMins":10080,"resetsAt":1791699338},"credits":{"hasCredits":false,"unlimited":false,"balance":"0"},"individualLimit":null,"spendControlReached":false,"planType":"plus","rateLimitReachedType":null}},"rateLimitResetCredits":{"availableCount":0,"credits":null},"accountId":"7d9e","rateLimitUpsell":null}}
    """

    static func run() {
        parsesBothWindows()
        skipsNotificationsAndOtherResponses()
        surfacesAnErrorResponse()
        recognizesNetworkFailures()
        fallsBackToTheSingleBucketView()
        skipsWindowsOfUnknownLength()
        resetLandsInTheFollowingMinute()
        historyOmitsProjectedResetsBeforeAWindowStarts()
        chartsZeroAfterResetAndRecordsResumedUsage()
        alertsKnowTheirProvider()
        layoutKeepsEveryProviderOnce()
        layoutFiltersAndFallsBack()
        layoutMovesWithinBounds()
        layoutSurvivesUnknownProviders()
    }

    private static let at = Date(timeIntervalSince1970: 1_791_200_000)

    static func parsesBothWindows() {
        let usage = try? CodexParser.parse(line: readResponse, requestID: 2, observedAt: at)
        Harness.equal(usage?.windows.count, 2, "two windows")
        Harness.equal(usage?.window(.fiveHour)?.usedPercent, 6, "primary is the 5-hour window")
        // 1_791_208_730 is hh:mm:50: rounded up to the minute, then one minute of grace.
        Harness.equal(usage?.window(.fiveHour)?.resetsAt, Date(timeIntervalSince1970: 1_791_208_800), "primary reset")
        Harness.equal(usage?.window(.sevenDay)?.usedPercent, 12, "secondary is the weekly window")
        Harness.equal(usage?.planType, "plus", "plan")
        Harness.equal(usage?.limitReached, nil, "no limit reached")
        Harness.equal(usage?.observedAt, at, "observedAt")
    }

    static func skipsNotificationsAndOtherResponses() {
        let notification = #"{"method":"account/updated","params":{"authMode":"chatgpt","planType":"plus"}}"#
        let initialize = #"{"id":1,"result":{"userAgent":"aiusage/0.160.0"}}"#
        Harness.check((try? CodexParser.parse(line: notification, requestID: 2, observedAt: at)) == .some(nil), "notification ignored")
        Harness.check((try? CodexParser.parse(line: initialize, requestID: 2, observedAt: at)) == .some(nil), "other response ignored")
        Harness.check((try? CodexParser.parse(line: "not json", requestID: 2, observedAt: at)) == .some(nil), "garbage ignored")
    }

    static func surfacesAnErrorResponse() {
        let line = #"{"id":2,"error":{"code":-32600,"message":"not logged in"}}"#
        do {
            _ = try CodexParser.parse(line: line, requestID: 2, observedAt: at)
            Harness.check(false, "error response should throw")
        } catch let error as CodexParser.ResponseError {
            Harness.equal(error.message, "not logged in", "error message")
            Harness.check(!error.isNetworkFailure, "sign-in error is not a network failure")
        } catch {
            Harness.check(false, "unexpected error \(error)")
        }
    }

    static func recognizesNetworkFailures() {
        // Verbatim from a real failure while chatgpt.com TLS handshakes were stalling.
        let real = "failed to fetch codex rate limits: error sending request for url (https://chatgpt.com/backend-api/wham/usage)"
        Harness.check(CodexParser.ResponseError(message: real).isNetworkFailure, "send failure is a network failure")
        Harness.check(!CodexParser.ResponseError(message: "malformed rateLimits response").isNetworkFailure,
                      "malformed response is not a network failure")
    }

    static func fallsBackToTheSingleBucketView() {
        let result: [String: Any] = ["rateLimits": [
            "primary": ["usedPercent": 40, "windowDurationMins": 300, "resetsAt": 1_791_208_730],
            "secondary": NSNull(),
            "rateLimitReachedType": "rate_limit_reached",
        ]]
        let usage = CodexParser.parse(rateLimitsResult: result, observedAt: at)
        Harness.equal(usage?.windows.map(\.kind), [.fiveHour], "only the reported window")
        Harness.equal(usage?.limitReached, "rate_limit_reached", "limit reached")
        Harness.equal(usage?.planType, nil, "no plan")
    }

    static func skipsWindowsOfUnknownLength() {
        let result: [String: Any] = ["rateLimits": [
            // Reversed order and a 30-day window: matched by length, unknown lengths dropped.
            "primary": ["usedPercent": 12, "windowDurationMins": 10080, "resetsAt": 1_791_699_338],
            "secondary": ["usedPercent": 3, "windowDurationMins": 43200, "resetsAt": 1_793_000_000],
        ]]
        let usage = CodexParser.parse(rateLimitsResult: result, observedAt: at)
        Harness.equal(usage?.windows.map(\.kind), [.sevenDay], "weekly kept, 30-day dropped")
    }

    static func resetLandsInTheFollowingMinute() {
        // Three readings of one instance seen live; the limit lifted at 18:12, not 18:11.
        let reported: [Double] = [1_791_454_257, 1_791_454_260, 1_791_454_261]
        let resets = Set(reported.map { CodexParser.effectiveReset($0) })
        Harness.equal(resets, [Date(timeIntervalSince1970: 1_791_454_320)], "jitter absorbed, one minute later")
    }

    static func historyOmitsProjectedResetsBeforeAWindowStarts() {
        let weeklyReset = at.addingTimeInterval(WindowKind.sevenDay.duration + 60)
        let projection = UsageWindow(kind: .sevenDay, usedPercent: 0, resetsAt: weeklyReset, observedAt: at)
        let zeroReading = UsageWindow(kind: .fiveHour, usedPercent: 0,
                                      resetsAt: at.addingTimeInterval(3600), observedAt: at)
        var usage = CodexUsage(observedAt: at, windows: [projection, zeroReading])
        Harness.equal(usage.historyWindows, [zeroReading], "only the started window is saved")
        Harness.equal(usage.window(.sevenDay), projection, "the quota display still receives its reported window")

        usage.windows[0].usedPercent = 1
        Harness.equal(usage.historyWindows, usage.windows, "usage proves the window started despite reset rounding")
    }

    static func chartsZeroAfterResetAndRecordsResumedUsage() {
        let kind = WindowKind.sevenDay
        let previousEnd = at.addingTimeInterval(-120)
        var history = UsageHistory()
        history.record(UsageWindow(kind: kind, usedPercent: 42, resetsAt: previousEnd,
                                   observedAt: previousEnd.addingTimeInterval(-300)))

        for observedAt in [at, at.addingTimeInterval(900)] {
            let projectedEnd = observedAt.addingTimeInterval(kind.duration + 60)
            let idle = UsageWindow(kind: kind, usedPercent: 0, resetsAt: projectedEnd, observedAt: observedAt)
            history.record(CodexUsage(observedAt: observedAt, windows: [idle]).historyWindows)
            let pages = history.instances(of: kind, including: idle)
            Harness.equal(pages.map(\.resetsAt), [previousEnd, projectedEnd], "idle polls keep a single live page")
            Harness.equal(pages.last?.points, [.init(at: observedAt, usedPercent: 0)], "chart shows the observed zero")
            Harness.equal(pages.last?.chartStartsAt, observedAt, "the zero reading is inside the plot")
        }
        Harness.equal(history.instances(of: kind).count, 1, "idle projections are absent from history")

        let resumedAt = at.addingTimeInterval(1800)
        let nextEnd = resumedAt.addingTimeInterval(kind.duration + 60)
        let resumed = UsageWindow(kind: kind, usedPercent: 5, resetsAt: nextEnd, observedAt: resumedAt)
        history.record(CodexUsage(observedAt: resumedAt, windows: [resumed]).historyWindows)
        let started = history.instances(of: kind)
        Harness.equal(started.map(\.resetsAt), [previousEnd, nextEnd], "the first new use starts a saved page")
        Harness.equal(started.last?.chartStartsAt, resumedAt, "reset rounding does not hide the first use")

        let creditedAt = resumedAt.addingTimeInterval(300)
        let credited = UsageWindow(kind: kind, usedPercent: 0, resetsAt: nextEnd, observedAt: creditedAt)
        history.record(CodexUsage(observedAt: creditedAt, windows: [credited]).historyWindows)
        Harness.equal(history.instances(of: kind).last?.points.map(\.usedPercent), [5, 0],
                      "a credit that resets usage within the same window is recorded")
    }

    static func alertsKnowTheirProvider() {
        let pace = Pace(usedPercent: 1, elapsedFraction: 0, budgetPercent: 0, deltaPercent: 0,
                        projectedPercent: nil, runoutAt: nil, status: .onTrack)
        let codex = UsageAlert(kind: .overPace, windowID: "codex.five_hour", resetsAt: at, pace: pace)
        Harness.equal(codex.provider, "codex", "codex provider")
        Harness.equal(codex.rateLimitWindow, .fiveHour, "codex window")
        Harness.equal(codex.claudeWindow, nil, "not a Claude window")
        let claude = UsageAlert(kind: .overPace, windowID: "claude.seven_day", resetsAt: at, pace: pace)
        Harness.equal(claude.claudeWindow, .sevenDay, "Claude window")
        let deepseek = UsageAlert(kind: .overPace, windowID: "deepseek.month", resetsAt: at, pace: pace)
        // Its suffix names a month, as OpenCode Go's does; alerts tell the two apart by provider.
        Harness.equal(deepseek.provider, "deepseek", "a budget belongs to DeepSeek")
        Harness.equal(deepseek.claudeWindow, nil, "a budget is no Claude window")
        let window = UsageWindow(kind: .sevenDay, usedPercent: 10, resetsAt: at)
        Harness.equal(PaceWindow.rateLimit(window, provider: "codex").id, "codex.seven_day", "pace window id")
        Harness.equal(PaceWindow.claude(window), PaceWindow.rateLimit(window, provider: "claude"), "claude is a rate-limit window")
    }

    static func layoutKeepsEveryProviderOnce() {
        let layout = ProviderLayout(order: [.deepseek, .deepseek, .claude])
        Harness.equal(layout.order, [.deepseek, .claude, .codex, .opencodego, .googleAI], "deduped, missing appended")
        Harness.equal(ProviderLayout().order, Provider.allCases, "default order")
    }

    static func layoutFiltersAndFallsBack() {
        let layout = ProviderLayout(order: [.codex, .claude, .deepseek], hiddenInPanel: [.claude],
                                    inMenuBar: [.deepseek, .codex])
        Harness.equal(layout.panel(enabled: [.claude, .codex, .deepseek]), [.codex, .deepseek], "hidden one skipped")
        Harness.equal(layout.panel(enabled: [.claude]), [], "disabled ones skipped")
        Harness.equal(layout.menuBar(enabled: [.claude, .codex, .deepseek]), [.codex, .deepseek], "menu bar in order")
        Harness.equal(layout.menuBar(enabled: [.claude]), [.claude], "falls back to Claude")
        Harness.equal(ProviderLayout(order: [.deepseek, .codex, .claude], inMenuBar: [.claude]).menuBar(enabled: [.codex, .deepseek]),
                      [.deepseek], "with Claude off, falls back to the first enabled provider")
        Harness.equal(layout.menuBar(enabled: []), [], "nothing enabled, nothing to show")
    }

    static func layoutMovesWithinBounds() {
        var layout = ProviderLayout()
        layout.move(.deepseek, by: -1)
        Harness.equal(layout.order, [.claude, .deepseek, .codex, .opencodego, .googleAI], "moved up")
        layout.move(.claude, by: -1)
        Harness.equal(layout.order, [.claude, .deepseek, .codex, .opencodego, .googleAI], "top stays")
        layout.move(.claude, by: 10)
        Harness.equal(layout.order, [.deepseek, .codex, .opencodego, .googleAI, .claude], "clamped to the bottom")
    }

    static func layoutSurvivesUnknownProviders() {
        let json = #"{"order":["deepseek","cursor","claude"],"hiddenInPanel":["cursor"],"inMenuBar":["deepseek"]}"#
        let layout = try? JSONDecoder().decode(ProviderLayout.self, from: Data(json.utf8))
        Harness.equal(layout?.order, [.deepseek, .claude, .codex, .opencodego, .googleAI], "unknown dropped, missing appended")
        Harness.equal(layout?.inMenuBar, [.deepseek], "menu bar kept")
        let roundTrip = (try? JSONEncoder().encode(layout)).flatMap { try? JSONDecoder().decode(ProviderLayout.self, from: $0) }
        Harness.equal(roundTrip, layout, "round trip")
    }
}
