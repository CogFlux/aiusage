import AIUsageCore
import Charts
import SwiftUI

/// The header button that opens and closes a block's chart.
struct ChartToggle: View {
    private enum Visibility {
        case provider(Provider)
        case binding(Binding<Bool>)
    }

    private let visibility: Visibility
    @EnvironmentObject var store: UsageStore

    init(provider: Provider) {
        visibility = .provider(provider)
    }

    init(isShown: Binding<Bool>) {
        visibility = .binding(isShown)
    }

    private var isShown: Bool {
        switch visibility {
        case let .provider(provider): return store.chartProviders.contains(provider)
        case let .binding(binding): return binding.wrappedValue
        }
    }

    var body: some View {
        Button {
            switch visibility {
            case let .provider(provider): store.toggleChart(provider)
            case let .binding(binding): binding.wrappedValue.toggle()
            }
        } label: {
            Image(systemName: "chart.xyaxis.line")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isShown ? Color.accentColor : Color.primary)
        .help(store.strings.chartToggle)
    }
}

/// Which window the chart shows. An object rather than `@State`, which is a macro the Command Line
/// Tools cannot expand.
final class ChartSelection: ObservableObject {
    @Published var kind: WindowKind?
    /// `UsageHistory.Instance.id`; nil follows the current window.
    @Published var instanceID: String?
}

private struct InspectableSeries {
    var points: [ChartSeries.Point]
    var label: String
    var estimateLabel: String
    var color: Color = .accentColor
    var interpolation: ChartSeries.Interpolation = .linear
    var recordsReadings = true
}

private final class ChartInspectionSelection: ObservableObject {
    @Published var date: Date?
    var value: Double = 0
}

/// Inspect every drawn segment, with distinct labels for readings, estimates and budget lines.
private struct ChartInspection: ViewModifier {
    let series: [InspectableSeries]
    let context: String
    let locale: Locale
    let hint: String
    let valueLabel: (Double) -> String
    @StateObject private var selection = ChartInspectionSelection()

    private var inspected: (point: ChartSeries.Point, recorded: Bool, label: String, color: Color)? {
        guard let date = selection.date else { return nil }
        return series.compactMap { line in
            ChartSeries.sample(at: date, points: line.points, interpolation: line.interpolation).map { sample in
                let recorded = sample.isRecorded && line.recordsReadings
                return (point: sample.point, recorded: recorded,
                        label: recorded ? line.label : line.estimateLabel, color: line.color)
            }
        }.min { abs($0.point.value - selection.value) < abs($1.point.value - selection.value) }
    }

    func body(content: Content) -> some View {
        content
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let frame = geometry[anchor]
                        ZStack(alignment: .top) {
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(SpatialTapGesture().onEnded { tap in
                                    guard frame.contains(tap.location),
                                          var date = proxy.value(atX: tap.location.x - frame.minX, as: Date.self),
                                          let value = proxy.value(atY: tap.location.y - frame.minY, as: Double.self) else {
                                        selection.date = nil
                                        return
                                    }
                                    // A small hit area makes real observations easy to select;
                                    // the rest of each segment follows the clicked time exactly.
                                    let readings = series.filter(\.recordsReadings).flatMap(\.points)
                                    if let nearest = readings.min(by: {
                                        abs($0.at.timeIntervalSince(date)) < abs($1.at.timeIntervalSince(date))
                                    }), let x = proxy.position(forX: nearest.at),
                                       let y = proxy.position(forY: nearest.value),
                                       hypot(frame.minX + x - tap.location.x, frame.minY + y - tap.location.y) <= 6 {
                                        date = nearest.at
                                    }
                                    // Empty plot space dismisses selection rather than snapping
                                    // vertically to a distant line at the same time.
                                    let hitsLine = series.contains { line in
                                        guard let sample = ChartSeries.sample(at: date, points: line.points,
                                                                             interpolation: line.interpolation),
                                              let x = proxy.position(forX: sample.point.at),
                                              let y = proxy.position(forY: sample.point.value) else { return false }
                                        return hypot(frame.minX + x - tap.location.x, frame.minY + y - tap.location.y) <= 6
                                    }
                                    guard hitsLine else {
                                        selection.date = nil
                                        return
                                    }
                                    let dismiss = selection.date.map {
                                        guard let x = proxy.position(forX: $0), let point = inspected,
                                              let y = proxy.position(forY: point.point.value) else { return false }
                                        return hypot(frame.minX + x - tap.location.x, frame.minY + y - tap.location.y) <= 4
                                    } ?? false
                                    selection.value = value
                                    selection.date = dismiss ? nil : date
                                })
                            if let inspected {
                                let point = inspected.point
                                if let x = proxy.position(forX: point.at),
                                   let y = proxy.position(forY: point.value) {
                                    let position = CGPoint(x: frame.minX + x, y: frame.minY + y)
                                    Path { path in
                                        path.move(to: CGPoint(x: position.x, y: frame.minY))
                                        path.addLine(to: CGPoint(x: position.x, y: frame.maxY))
                                        path.move(to: CGPoint(x: frame.minX, y: position.y))
                                        path.addLine(to: CGPoint(x: frame.maxX, y: position.y))
                                    }
                                    .stroke(inspected.color.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                    .allowsHitTesting(false)
                                    Circle().fill(inspected.recorded ? inspected.color : Color(nsColor: .windowBackgroundColor))
                                        .overlay(Circle().stroke(inspected.color, lineWidth: 1.5))
                                        .frame(width: 7, height: 7)
                                        .position(position)
                                        .allowsHitTesting(false)
                                    Text(point.at.formatted(Date.FormatStyle.dateTime.month(.abbreviated).day()
                                        .hour().minute().second().locale(locale)) + " · " + valueLabel(point.value)
                                         + " · " + inspected.label)
                                        .font(.caption2.monospacedDigit())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                                        .padding(.top, frame.minY + 2)
                                        .allowsHitTesting(false)
                                }
                            }
                        }
                    }
                }
            }
            .help(hint)
            .onChange(of: context) { selection.date = nil }
    }
}

/// Used percentage over one window instance, from its start to its reset, against the even-pace
/// line the pace numbers use. Pages back through the instances the history still holds.
struct UsageChart: View {
    let kinds: [WindowKind]
    @ObservedObject var history: HistoryStore
    /// The window the provider reports now, per kind.
    let current: (WindowKind) -> UsageWindow?
    /// The pace origin in effect for the current window, per kind.
    let checkpoint: (WindowKind) -> PaceCheckpoint?
    let now: Date
    @EnvironmentObject var store: UsageStore
    @StateObject private var selection = ChartSelection()

    private var s: Strings { store.strings }

    private var kind: WindowKind {
        if let chosen = selection.kind, kinds.contains(chosen) { return chosen }
        return kinds.contains(store.menuBarKind) ? store.menuBarKind : kinds[0]
    }

    private func shownIndex(in list: [UsageHistory.Instance], following defaultIndex: Int?) -> Int? {
        if let id = selection.instanceID, let index = list.firstIndex(where: { $0.id == id }) { return index }
        return defaultIndex
    }

    var body: some View {
        let live = current(kind)
        let list = history.history.instances(of: kind, including: live)
        let defaultIndex = live.flatMap { window in
            list.lastIndex { abs($0.resetsAt.timeIntervalSince(window.resetsAt)) <= UsageHistory.sameInstanceTolerance }
        } ?? list.indices.last
        let index = shownIndex(in: list, following: defaultIndex)
        VStack(alignment: .leading, spacing: 6) {
            controls(list, selected: index, following: defaultIndex)
            if let index {
                let instance = list[index]
                if instance.points.isEmpty {
                    empty
                } else {
                    let start = instance.chartStartsAt
                    let live = now < instance.resetsAt && now >= start
                    UsageWindowPlot(kind: instance.kind, start: start, end: instance.resetsAt,
                                    segments: UsageHistory.segments(instance),
                                    checkpoint: live ? checkpoint(instance.kind) : nil, now: now)
                        .id(instance.id)
                }
            } else {
                empty
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func controls(_ list: [UsageHistory.Instance], selected index: Int?, following defaultIndex: Int?) -> some View {
        HStack(spacing: 6) {
            if kinds.count > 1 {
                Picker("", selection: Binding(get: { kind }, set: {
                    selection.kind = $0
                    selection.instanceID = nil
                })) {
                    ForEach(kinds, id: \.self) { Text($0.shortLabel).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Spacer(minLength: 4)
            arrow("chevron.left", label: s.chartEarlier) { step(-1, in: list, following: defaultIndex) }
                .disabled((index ?? 0) <= 0)
            ZStack {
                // Reserve the widest date range so changing pages keeps both buttons in place.
                let shownID = index.map { list[$0].id }
                ForEach(list) { instance in
                    let isShown = instance.id == shownID
                    Text(rangeLabel(instance))
                        .opacity(isShown ? 1 : 0)
                        .accessibilityHidden(!isShown)
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .layoutPriority(1)
            arrow("chevron.right", label: s.chartLater) { step(1, in: list, following: defaultIndex) }
                .disabled(index.map { $0 >= list.count - 1 } ?? true)
        }
    }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .help(label)
    }

    private func step(_ offset: Int, in list: [UsageHistory.Instance], following defaultIndex: Int?) {
        guard let index = shownIndex(in: list, following: defaultIndex), list.indices.contains(index + offset) else { return }
        let target = index + offset
        // Returning to the default page resumes following the provider's current window.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selection.instanceID = target == defaultIndex ? nil : list[target].id
        }
    }

    private var empty: some View {
        Text(s.chartEmpty)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .center)
    }

    /// A 5-hour window shows its hours and, for older windows, its day.
    private func rangeLabel(_ instance: UsageHistory.Instance) -> String {
        let locale = store.locale
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(locale)
        let time = Date.FormatStyle.dateTime.hour().minute().locale(locale)
        let start = instance.chartStartsAt
        if instance.kind == .fiveHour {
            let range = start.formatted(time) + "–" + instance.resetsAt.formatted(time)
            return Calendar.current.isDate(start, inSameDayAs: now) ? range : start.formatted(day) + " " + range
        }
        return start.formatted(day) + " – " + instance.resetsAt.formatted(day)
    }
}

/// The used-percentage plot shared by sampled quota windows and API cost buckets.
struct UsageWindowPlot: View {
    let kind: WindowKind
    let start: Date
    let end: Date
    let segments: [UsageHistory.Segment]
    let checkpoint: PaceCheckpoint?
    let now: Date
    var showsOverage = false
    @EnvironmentObject var store: UsageStore

    private var s: Strings { store.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            chart
            legend
        }
    }

    private var chart: some View {
        let target = PaceConfig().targetPercent
        let live = now < end && now >= start
        // A re-pace or credit origin is known only for the window being reported now.
        let origin = live ? checkpoint.flatMap { cp in
            cp.at >= start && cp.at < end ? cp : nil
        } : nil
        let peak = showsOverage ? segments.flatMap(\.points).map(\.usedPercent).max() ?? 100 : 100
        let upper = max(100, (peak / 50).rounded(.up) * 50)
        var inspectionSeries = segments.map { segment in
            InspectableSeries(points: segment.points.map { ChartSeries.Point(at: $0.at, value: $0.usedPercent) },
                              label: s.chartRecorded,
                              estimateLabel: segment.measured ? s.chartInterpolated : s.chartGapEstimate,
                              color: segment.measured ? .accentColor : .secondary)
        }
        inspectionSeries.append(InspectableSeries(
            points: [.init(at: start, value: 0), .init(at: end, value: target)],
            label: s.budget, estimateLabel: s.budget, color: .secondary, recordsReadings: false))
        if let origin {
            inspectionSeries.append(InspectableSeries(
                points: [.init(at: origin.at, value: origin.usedPercent), .init(at: end, value: target)],
                label: s.budget, estimateLabel: s.budget, color: .secondary, recordsReadings: false))
        }
        return Chart {
            LineMark(x: .value("Time", start), y: .value("Percent", 0), series: .value("Line", "pace"))
                .foregroundStyle(Color.secondary.opacity(origin == nil ? 0.7 : 0.3))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            LineMark(x: .value("Time", end), y: .value("Percent", target), series: .value("Line", "pace"))
                .foregroundStyle(Color.secondary.opacity(origin == nil ? 0.7 : 0.3))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            if let origin {
                LineMark(x: .value("Time", origin.at), y: .value("Percent", origin.usedPercent), series: .value("Line", "repace"))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                LineMark(x: .value("Time", end), y: .value("Percent", target), series: .value("Line", "repace"))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(Array(segments.enumerated()), id: \.offset) { offset, segment in
                if segment.measured, segment.points.count == 1, let point = segment.points.first {
                    PointMark(x: .value("Time", point.at), y: .value("Percent", point.usedPercent))
                        .symbolSize(12)
                        .foregroundStyle(Color.accentColor)
                } else {
                    ForEach(Array(segment.points.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Time", point.at), y: .value("Percent", point.usedPercent),
                                 series: .value("Line", "used\(offset)"))
                            .foregroundStyle(segment.measured ? Color.accentColor : Color.secondary.opacity(0.6))
                            .lineStyle(segment.measured
                                ? StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                                : StrokeStyle(lineWidth: 1, dash: [1.5, 2.5]))
                    }
                }
            }
            if live {
                RuleMark(x: .value("Time", now))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...upper)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, upper / 2, upper]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let percent = value.as(Double.self) {
                        Text(percent.formatted(.number.precision(.fractionLength(0...1)).locale(store.locale)) + "%")
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let date = value.as(Date.self) { Text(axisLabel(date, kind: kind)) }
                }
            }
        }
        .font(.caption2)
        .frame(height: 130)
        .modifier(ChartInspection(
            series: inspectionSeries,
            context: "\(kind.rawValue)@\(end.timeIntervalSince1970)", locale: store.locale, hint: s.chartInspect,
            valueLabel: { $0.formatted(.number.precision(.fractionLength(0...6)).locale(store.locale)) + "%" }
        ))
    }

    private var legend: some View {
        let hasGap = segments.contains { !$0.measured }
        return HStack(spacing: 12) {
            swatch(Color.accentColor, StrokeStyle(lineWidth: 2), s.used)
            swatch(Color.secondary.opacity(0.7), StrokeStyle(lineWidth: 1, dash: [3, 3]), s.budget)
            if hasGap {
                swatch(Color.secondary.opacity(0.6), StrokeStyle(lineWidth: 1, dash: [1.5, 2.5]), s.chartGap)
            }
            Spacer()
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func swatch(_ color: Color, _ style: StrokeStyle, _ label: String) -> some View {
        HStack(spacing: 4) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 4))
                path.addLine(to: CGPoint(x: 14, y: 4))
            }
            .stroke(color, style: style)
            .frame(width: 14, height: 8)
            Text(label)
        }
    }

    private func axisLabel(_ date: Date, kind: WindowKind) -> String {
        let locale = store.locale
        switch kind {
        case .fiveHour: return date.formatted(Date.FormatStyle.dateTime.hour().minute().locale(locale))
        case .sevenDay: return date.formatted(Date.FormatStyle.dateTime.weekday(.abbreviated).locale(locale))
        case .month: return date.formatted(Date.FormatStyle.dateTime.month(.defaultDigits).day().locale(locale))
        }
    }
}

/// DeepSeek has no windows: its chart is the balance over the last 30 days, from the ledger's
/// change points, each held until the next.
struct BalanceChart: View {
    @EnvironmentObject var store: UsageStore
    @EnvironmentObject var deepseek: DeepSeekStore

    static let span: TimeInterval = 30 * 86400

    private struct Step: Identifiable {
        var at: Date
        var balance: Double
        var id: Date { at }
    }

    private var steps: [Step] {
        let from = deepseek.now.addingTimeInterval(-Self.span)
        let samples = deepseek.ledger.samples
        // The last change before the range sets the level the range opens at.
        let opening = samples.last { $0.at < from }.map { Step(at: from, balance: $0.balance) }
        var steps = (opening.map { [$0] } ?? []) + samples.filter { $0.at >= from }.map { Step(at: $0.at, balance: $0.balance) }
        if let last = steps.last, let seen = deepseek.ledger.lastObservedAt, seen > last.at {
            steps.append(Step(at: seen, balance: last.balance))
        }
        return steps
    }

    var body: some View {
        let steps = steps
        VStack(alignment: .leading, spacing: 6) {
            if steps.count < 2 {
                Text(store.strings.chartEmpty)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .center)
            } else {
                Chart(steps) { step in
                    LineMark(x: .value("Time", step.at), y: .value("Balance", step.balance))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Color.accentColor)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let amount = value.as(Double.self) { Text(deepseek.money(amount, compact: true)) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date.formatted(Date.FormatStyle.dateTime.month(.defaultDigits).day().locale(store.locale)))
                            }
                        }
                    }
                }
                .font(.caption2)
                .frame(height: 130)
                .modifier(ChartInspection(
                    series: [InspectableSeries(points: steps.map { ChartSeries.Point(at: $0.at, value: $0.balance) },
                                               label: store.strings.chartRecorded,
                                               estimateLabel: store.strings.chartHeld, interpolation: .stepEnd)],
                    context: "balance", locale: store.locale, hint: store.strings.chartInspect,
                    valueLabel: { deepseek.money($0, compact: false) }
                ))
                Text(store.strings.deepseekBalance)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}
