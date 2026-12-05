import Foundation

public enum OpenAIAPICredits {
    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    public static func calendarMonth(containing date: Date) -> DateInterval {
        utcCalendar.dateInterval(of: .month, for: date)!
    }

    public static func costsQueryEnd(for period: DateInterval, now: Date) -> Date {
        guard now > period.start, now < period.end else { return min(now, period.end) }
        // A cutoff inside today's daily bucket omits it from the Costs response.
        // Request through the next UTC midnight to include costs recorded today.
        return utcCalendar.dateInterval(of: .day, for: now)?.end ?? now
    }

    public struct BillingCycle: Equatable {
        public enum Source {
            case subscription, estimated, manual
        }

        public let period: DateInterval
        public let source: Source
    }

    public static func billingCycle(containing date: Date, subscription: CodexSubscription?,
                                    manualPeriod: DateInterval?) -> BillingCycle? {
        if let manualPeriod, manualPeriod.start <= date, date < manualPeriod.end {
            return BillingCycle(period: manualPeriod, source: .manual)
        }
        guard let period = subscriptionCycle(containing: date, subscription: subscription) else { return nil }
        return BillingCycle(period: period, source: subscription?.activeUntil == period.end ? .subscription : .estimated)
    }

    /// A current Pro subscription gives the billing timestamps directly. If only
    /// its end is available, use one month of costs leading up to that timestamp. Codex
    /// sometimes retains the old claims just after a renewal, so estimate one additional cycle.
    public static func subscriptionCycle(containing date: Date, subscription: CodexSubscription?) -> DateInterval? {
        guard let subscription, CodexSubscription.isProPlan(subscription.plan),
              let end = subscription.activeUntil else { return nil }
        if date >= end {
            // An observed Jan 31 → Feb 28 cycle points to a Mar 31 anniversary.
            let nextEnd: Date?
            if let start = subscription.activeStart,
               utcCalendar.date(byAdding: .month, value: 1, to: start) == end {
                nextEnd = utcCalendar.date(byAdding: .month, value: 2, to: start)
            } else {
                nextEnd = utcCalendar.date(byAdding: .month, value: 1, to: end)
            }
            guard let nextEnd, date < nextEnd else { return nil }
            return DateInterval(start: end, end: nextEnd)
        }
        guard let previousMonth = utcCalendar.date(byAdding: .month, value: -1, to: end) else { return nil }
        let start: Date
        if let activeStart = subscription.activeStart, end.timeIntervalSince(activeStart) <= 32 * 86_400 {
            start = activeStart
        } else {
            start = previousMonth
        }
        guard start <= date else { return nil }
        return DateInterval(start: start, end: end)
    }

    public static func pace(for window: UsageWindow, cycle: DateInterval, now: Date,
                            checkpoint: PaceCheckpoint?) -> Pace {
        var budget = PaceWindow.rateLimit(window, provider: "openai-api", checkpoint: checkpoint)
        // Use the subscription's real start, including months with a shortened billing period.
        budget.startsAt = cycle.start
        return PaceCalculator.compute(budget, now: now)
    }

    public struct CostBucket: Decodable, Sendable {
        private struct Result: Decodable {
            struct Amount: Decodable {
                let value: Decimal
                let currency: String
            }

            let amount: Amount
        }

        public let end: Date
        public let spend: Decimal

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            end = Date(timeIntervalSince1970: try container.decode(Double.self, forKey: .end))
            var spend: Decimal = 0
            for result in try container.decode([Result].self, forKey: .results) {
                let amount = result.amount
                guard amount.currency.lowercased() == "usd" else {
                    throw DecodingError.dataCorruptedError(forKey: .results, in: container,
                                                           debugDescription: "Expected costs in USD")
                }
                spend += amount.value
            }
            self.spend = spend
        }

        private enum CodingKeys: String, CodingKey {
            case end = "end_time"
            case results
        }
    }

    public struct CostsPage: Decodable {
        public let buckets: [CostBucket]
        public let nextPage: String?

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            buckets = try container.decode([CostBucket].self, forKey: .data)
            if try container.decode(Bool.self, forKey: .hasMore) {
                let cursor = try container.decode(String.self, forKey: .nextPage)
                guard !cursor.isEmpty else {
                    throw DecodingError.dataCorruptedError(forKey: .nextPage, in: container,
                                                           debugDescription: "Empty costs page cursor")
                }
                nextPage = cursor
            } else {
                nextPage = nil
            }
        }

        private enum CodingKeys: String, CodingKey {
            case data
            case nextPage = "next_page"
            case hasMore = "has_more"
        }
    }

    /// Cumulative spend at each reported bucket's end. A partial last bucket
    /// belongs at the request cutoff, not in the future.
    public static func spendingPoints(buckets: [CostBucket], cycle: DateInterval, through: Date,
                                      allowance: Decimal) -> [UsageHistory.Point] {
        let cutoff = min(through, cycle.end)
        guard allowance > 0, cutoff > cycle.start else { return [] }
        var totalsByEnd: [Date: Decimal] = [:]
        for bucket in buckets where bucket.end > cycle.start {
            totalsByEnd[min(bucket.end, cutoff), default: 0] += bucket.spend
        }
        if totalsByEnd.isEmpty { totalsByEnd[cutoff] = 0 }
        var points: [UsageHistory.Point] = [.init(at: cycle.start, usedPercent: 0)]
        var spend: Decimal = 0
        for end in totalsByEnd.keys.sorted() {
            spend += totalsByEnd[end, default: 0]
            let percent = NSDecimalNumber(decimal: max(0, spend) / allowance * 100).doubleValue
            if percent.isFinite { points.append(.init(at: end, usedPercent: percent)) }
        }
        return points
    }
}
