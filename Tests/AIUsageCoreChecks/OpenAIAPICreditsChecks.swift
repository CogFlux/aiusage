import AIUsageCore
import Foundation

enum OpenAIAPICreditsChecks {
    static func run() {
        let iso = ISO8601DateFormatter()
        let february = iso.date(from: "2027-02-15T12:00:00Z")!
        let start = iso.date(from: "2027-01-31T16:30:00Z")!
        let end = iso.date(from: "2027-02-28T16:30:00Z")!
        let januaryStart = iso.date(from: "2027-01-01T00:00:00Z")!
        let februaryStart = iso.date(from: "2027-02-01T00:00:00Z")!
        let marchStart = iso.date(from: "2027-03-01T00:00:00Z")!
        let beforeUTCRollover = iso.date(from: "2027-02-01T07:59:59+08:00")!
        Harness.equal(OpenAIAPICredits.calendarMonth(containing: beforeUTCRollover),
                      DateInterval(start: januaryStart, end: februaryStart), "API month follows UTC even after local midnight")
        Harness.equal(OpenAIAPICredits.calendarMonth(containing: februaryStart),
                      DateInterval(start: februaryStart, end: marchStart), "API spend rolls over at midnight UTC on the first")
        let februaryMonth = DateInterval(start: februaryStart, end: marchStart)
        Harness.equal(OpenAIAPICredits.costsQueryEnd(for: februaryMonth, now: february),
                      iso.date(from: "2027-02-16T00:00:00Z")!, "API costs request includes today's UTC bucket")
        let beforeMarch = iso.date(from: "2027-02-28T23:59:59Z")!
        Harness.equal(OpenAIAPICredits.costsQueryEnd(for: februaryMonth, now: beforeMarch),
                      marchStart, "API costs cutoff at month end stays exclusive of the next month")
        Harness.equal(OpenAIAPICredits.costsQueryEnd(for: februaryMonth, now: marchStart.addingTimeInterval(60)),
                      marchStart, "A completed API costs period retains its original end")
        let nearRenewal = DateInterval(start: start, end: end)
        Harness.equal(OpenAIAPICredits.costsQueryEnd(for: nearRenewal, now: end.addingTimeInterval(-60)),
                      marchStart, "An active Pro cycle ending later today includes today's recorded costs")
        let subscription = CodexSubscription(plan: "pro_200", activeStart: start, activeUntil: end)
        let detected = OpenAIAPICredits.subscriptionCycle(containing: february, subscription: subscription)
        Harness.equal(detected, DateInterval(start: start, end: end), "Pro billing timestamps take precedence over an estimated day")
        let nextEnd = iso.date(from: "2027-03-31T16:30:00Z")!
        Harness.equal(OpenAIAPICredits.subscriptionCycle(containing: end, subscription: subscription),
                      DateInterval(start: end, end: nextEnd), "stale February claims preserve the 31st for one cycle")
        Harness.equal(OpenAIAPICredits.subscriptionCycle(containing: nextEnd, subscription: subscription), nil,
                      "stale claims are not projected beyond one extra cycle")
        let aprilEnd = iso.date(from: "2027-04-30T16:30:00Z")!
        Harness.equal(OpenAIAPICredits.billingCycle(containing: nextEnd, subscription: subscription,
                                                   manualPeriod: nil, currentPlan: "pro")?.period,
                      DateInterval(start: nextEnd, end: aprilEnd),
                      "A current reading for the same tier lets stale claims estimate later periods")
        let mayEnd = iso.date(from: "2027-05-31T16:30:00Z")!
        Harness.equal(OpenAIAPICredits.subscriptionCycle(containing: aprilEnd, subscription: subscription, currentPlan: "pro_200"),
                      DateInterval(start: aprilEnd, end: mayEnd), "The estimate retains the original month-end anniversary")
        Harness.equal(OpenAIAPICredits.subscriptionCycle(containing: nextEnd, subscription: subscription, currentPlan: "prolite"),
                      nil, "A different Pro tier cannot extend the old billing dates")
        Harness.equal(OpenAIAPICredits.subscriptionCycle(containing: end, subscription: subscription, currentPlan: "plus"),
                      nil, "A reported downgrade prevents estimates based on the expired Pro dates")
        let fresh = CodexSubscription(plan: "pro_200", activeStart: end, activeUntil: nextEnd)
        Harness.equal(OpenAIAPICredits.subscriptionCycle(containing: nextEnd.addingTimeInterval(-1), subscription: fresh),
                      DateInterval(start: end, end: nextEnd), "updated claims supply the next actual cycle")
        let endOnly = CodexSubscription(plan: "pro", activeStart: nil, activeUntil: end)
        let estimated = OpenAIAPICredits.subscriptionCycle(containing: february, subscription: endOnly)
        Harness.equal(estimated?.start, iso.date(from: "2027-01-28T16:30:00Z"), "missing start uses one month before renewal")
        Harness.equal(estimated?.end, end, "estimating the start keeps the exact renewal timestamp")
        let plus = CodexSubscription(plan: "plus", activeStart: start, activeUntil: end)
        Harness.equal(OpenAIAPICredits.subscriptionCycle(containing: february, subscription: plus), nil,
                      "Plus renewal is not used as the API grant cycle")

        let manual = DateInterval(start: february, end: marchStart)
        func selectedCycle(at date: Date, subscription: CodexSubscription?) -> OpenAIAPICredits.BillingCycle? {
            OpenAIAPICredits.billingCycle(containing: date, subscription: subscription, manualPeriod: manual)
        }
        Harness.equal(selectedCycle(at: february, subscription: nil)?.period, manual,
                      "A manual period supplies billing dates when the sign-in does not have them")
        Harness.equal(selectedCycle(at: february, subscription: subscription)?.source, .manual,
                      "The manual period takes precedence at its start")
        Harness.equal(selectedCycle(at: february.addingTimeInterval(-1), subscription: subscription)?.source, .subscription,
                      "A future manual period keeps automatic dates until it begins")
        Harness.equal(selectedCycle(at: marchStart, subscription: subscription)?.source, .estimated,
                      "Automatic detection resumes at the exclusive end of the manual period")
        Harness.equal(selectedCycle(at: marchStart, subscription: nil), nil,
                      "An expired manual period is never projected into a new cycle")
        Harness.equal(OpenAIAPICredits.billingCycle(containing: february, subscription: subscription, manualPeriod: nil)?.period,
                      detected, "Clearing the manual period restores the detected dates")
        Harness.equal(OpenAIAPICredits.standardAllowance(for: "prolite"), 100, "Pro 100 standard allowance")
        Harness.equal(OpenAIAPICredits.standardAllowance(for: "pro"), 200, "Pro 200 standard allowance")
        Harness.equal(OpenAIAPICredits.standardAllowance(for: "promax"), 500, "Pro 500 standard allowance")
        Harness.equal(OpenAIAPICredits.standardAllowance(for: "plus"), nil, "Plus has no Pro allowance estimate")

        let cycle = DateInterval(start: start, end: end)
        let midpoint = start.addingTimeInterval(cycle.duration / 2)
        let window = UsageWindow(kind: .month, usedPercent: 70, resetsAt: end, observedAt: midpoint)
        let pace = OpenAIAPICredits.pace(for: window, cycle: cycle, now: midpoint, checkpoint: nil)
        Harness.close(pace.budgetPercent, 49.5, "API baseline uses the actual subscription start")

        var checkpoints = CheckpointBook()
        checkpoints.repace(window, now: midpoint)
        let checkpoint = checkpoints.checkpoint(for: window)
        let later = midpoint.addingTimeInterval(cycle.duration / 4)
        let repaced = OpenAIAPICredits.pace(for: window, cycle: cycle, now: later, checkpoint: checkpoint)
        Harness.close(repaced.budgetPercent, 84.5, "API re-pace spreads the remaining allowance to renewal")
        checkpoints.clear(.month)
        Harness.equal(checkpoints.checkpoint(for: window), nil, "clearing API re-pace restores the baseline")

        let page = decode("""
            {"data":[{"end_time":2000,"results":[{"amount":{"value":0.20,"currency":"usd"}}]},
                     {"end_time":1000,"results":[{"amount":{"value":0.13,"currency":"usd"}},
                                 {"amount":{"value":-0.03,"currency":"USD"}}]},
                     {"end_time":2000,"results":[]}],
             "has_more":true,"next_page":"next"}
            """)
        let buckets = page?.buckets ?? []
        Harness.equal(buckets.reduce(Decimal.zero) { $0 + $1.spend }, Decimal(string: "0.30"),
                      "costs include all buckets and adjustments")
        Harness.equal(page?.nextPage, "next", "costs continuation cursor is decoded")
        let chartCycle = DateInterval(start: Date(timeIntervalSince1970: 500), end: Date(timeIntervalSince1970: 3000))
        let cutoff = Date(timeIntervalSince1970: 1500)
        let points = OpenAIAPICredits.spendingPoints(buckets: buckets, cycle: chartCycle, through: cutoff, allowance: 1)
        Harness.equal(points, [
            .init(at: chartCycle.start, usedPercent: 0),
            .init(at: Date(timeIntervalSince1970: 1000), usedPercent: 10),
            .init(at: cutoff, usedPercent: 30),
        ], "API chart starts at renewal, orders costs and ends its partial bucket at the refresh time")
        Harness.equal(decode("""
            {"data":[],"has_more":false,"next_page":null}
            """)?.buckets.count, 0, "empty costs page has no buckets")
        let noSpend = OpenAIAPICredits.spendingPoints(buckets: [], cycle: chartCycle, through: cutoff, allowance: 1)
        Harness.equal(noSpend.last, .init(at: cutoff, usedPercent: 0), "empty costs show zero used through the refresh")
        Harness.check(decode("""
            {"data":[],"has_more":true,"next_page":null}
            """) == nil, "missing continuation cannot silently undercount spend")
        Harness.check(decode("""
            {"data":[{"end_time":1000,"results":[{"amount":{"value":4,"currency":"eur"}}]}],"has_more":false}
            """) == nil, "non-USD costs cannot be used for a USD estimate")
    }

    private static func decode(_ json: String) -> OpenAIAPICredits.CostsPage? {
        try? JSONDecoder().decode(OpenAIAPICredits.CostsPage.self, from: Data(json.utf8))
    }
}
