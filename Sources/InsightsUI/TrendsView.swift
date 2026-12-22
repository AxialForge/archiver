import Charts
import InsightsCore
import SwiftUI

struct TrendsView: View {
    @Bindable var model: InsightsModel
    @State private var showsTable = false

    var body: some View {
        let t = model.trends
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Picker("Period", selection: $model.period) { ForEach(InsightsModel.Period.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Toggle("Show as Table", isOn: $showsTable).toggleStyle(.button)
                }
                if t.isEmpty { ContentUnavailableView("Nothing in this period", systemImage: "chart.bar.xaxis", description: Text("Choose a longer one.")).frame(minHeight: 300) } else {
                    HStack(spacing: 12) {
                        Tile(value: t.totals.messages.formatted(), label: "Messages", detail: "\(t.totals.sent.formatted()) sent, \(t.totals.received.formatted()) received")
                        Tile(value: t.totals.calls.formatted(), label: "Calls", detail: "\(t.totals.missed.formatted()) missed")
                        Tile(value: t.totals.callSeconds > 0 ? Words.length(t.totals.callSeconds) : "None", label: "Time on calls", detail: average(t.totals))
                        Tile(value: t.ranked.count.formatted(), label: "People and numbers", detail: "\(t.ranked.count { $0.person.isContact }.formatted()) in your contacts")
                    }
                    Card(title: "Over time", note: "Per \(unit(t.unit)), without spam. Messages include group chats. Each chart has its own scale. The last \(unit(t.unit)) is not over yet.") {
                        if showsTable { BucketTable(trends: t) } else {
                            ForEach(Insights.Kind.allCases, id: \.self) { k in if let b = t.buckets[k], b.contains(where: { $0.count > 0 }) { KindChart(kind: k, buckets: b, trends: t) } }
                        }
                    }
                    MostContact(model: model)
                    Card(title: "When you are in touch", note: "Messages and calls by hour, in this Mac's time zone.") { Hours(hours: t.hours, showsTable: showsTable) }
                    if !t.spam.isEmpty { SpamCard(trends: t) }
                }
            }
            .padding(24).frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Trends").navigationSubtitle("")
    }

    private func average(_ t: Insights.Totals) -> String {
        t.answered > 0 ? "\(Words.length(t.callSeconds / Double(t.answered))) on average" : ""
    }
    private func unit(_ u: Calendar.Component) -> String { u == .year ? "year" : u == .month ? "month" : "week" }
}

func bucketName(_ d: Date, _ unit: Calendar.Component) -> String {
    switch unit {
    case .year: d.formatted(.dateTime.year())
    case .month: d.formatted(.dateTime.month(.abbreviated).year())
    default: "Week of " + d.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// One kind per chart: a few voicemails would vanish next to thousands of messages.
private struct KindChart: View {
    let kind: Insights.Kind, buckets: [Insights.Bucket], trends: InsightsModel.Trends
    @State private var hovered: Date?

    var body: some View {
        let unit = trends.unit, chosen = hovered.flatMap { h in buckets.last { $0.start <= h } }, begins = buckets.first!.start
        let slots = max(1, trends.domain.upperBound.timeIntervalSince(trends.domain.lowerBound) / (unit == .year ? 31_536_000 : unit == .month ? 2_630_000 : 604_800))
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(kind.color).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(kind.title).fontWeight(.medium)
                Spacer()
                Text(chosen.map { "\(bucketName($0.start, unit)): \($0.count.formatted())" } ?? " ").foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.callout)
            Chart {
                // Before the data begins there is no zero, only nothing known.
                if begins > trends.domain.lowerBound {
                    RectangleMark(xStart: .value("From", trends.domain.lowerBound), xEnd: .value("To", begins)).foregroundStyle(.gray.opacity(0.10))
                        .annotation(position: .overlay, alignment: .center) { Text("Not archived yet").font(.caption).foregroundStyle(.secondary) }
                }
                ForEach(buckets) { b in
                    BarMark(x: .value("Time", b.start, unit: unit), y: .value(kind.title, b.count), width: .fixed(min(24, max(2, 780 / slots - 2))))
                        .foregroundStyle(kind.color.opacity(chosen == nil || chosen == b ? 1 : 0.45)).cornerRadius(3)
                        .accessibilityLabel(bucketName(b.start, unit)).accessibilityValue("\(b.count) \(kind.title.lowercased())")
                }
            }
            .chartXScale(domain: trends.domain).chartXSelection(value: $hovered)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel() } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { AxisValueLabel(format: unit == .year ? .dateTime.year() : unit == .month ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.month(.abbreviated).day()) } }
            .frame(height: 110)
        }
        .padding(.top, 6)
    }
}

private struct BucketTable: View {
    let trends: InsightsModel.Trends
    var body: some View {
        let starts = Set(trends.buckets.values.flatMap { $0.map(\.start) }).sorted(by: >)
        Grid(alignment: .trailing, horizontalSpacing: 28, verticalSpacing: 6) {
            GridRow { Text("").gridColumnAlignment(.leading); ForEach(Insights.Kind.allCases, id: \.self) { Text($0.title) } }.foregroundStyle(.secondary)
            ForEach(starts, id: \.self) { s in
                GridRow {
                    Text(bucketName(s, trends.unit))
                    // A dash is "not archived yet", which is not zero.
                    ForEach(Insights.Kind.allCases, id: \.self) { k in Text(trends.buckets[k]?.first { $0.start == s }.map { $0.count.formatted() } ?? "–").monospacedDigit() }
                }
            }
        }
        .font(.callout).textSelection(.enabled)
    }
}

private struct MostContact: View {
    let model: InsightsModel
    enum Measure: String, CaseIterable, Identifiable { case messages = "Messages", calls = "Time on Calls"; var id: Self { self } }
    @State private var measure = Measure.messages

    var body: some View {
        func value(_ r: Insights.Ranked) -> Double { measure == .messages ? Double(r.totals.messages) : r.totals.callSeconds }
        let list = Array(model.trends.ranked.filter { value($0) > 0 }.sorted { value($0) > value($1) }.prefix(10)), most = list.first.map(value) ?? 1
        return Card(title: "Most contact", note: "One-to-one only. Group chats are left out, because their messages are not for one person.") {
            Picker("Measure", selection: $measure) { ForEach(Measure.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            if list.isEmpty { Text("None in this period.").foregroundStyle(.secondary) }
            VStack(spacing: 2) {
                ForEach(list) { r in
                    Button { model.show(r.person) } label: {
                        HStack(spacing: 10) {
                            Text(r.person.name).lineLimit(1).frame(width: 190, alignment: .leading)
                            GeometryReader { g in
                                HStack(spacing: 8) {
                                    UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4).fill(measure == .messages ? Insights.Kind.message.color : Insights.Kind.call.color)
                                        .frame(width: max(3, (g.size.width - 90) * value(r) / most), height: 14)
                                    Text(measure == .messages ? r.totals.messages.formatted() : Words.length(r.totals.callSeconds)).font(.callout).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                                }
                                .frame(maxHeight: .infinity)
                            }
                            .frame(height: 24)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).help(measure == .messages ? "\(r.totals.sent.formatted()) sent, \(r.totals.received.formatted()) received" : Words.count(r.totals.calls, "call", "calls"))
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                }
            }
        }
    }
}

/// Darker is more. One hue, because it is one measure.
private struct Hours: View {
    let hours: [[Int]], showsTable: Bool
    @State private var hovered: (day: Int, hour: Int)?

    var body: some View {
        let most = max(1, hours.flatMap { $0 }.max() ?? 1), first = Calendar.current.firstWeekday - 1, names = Calendar.current.shortWeekdaySymbols
        VStack(alignment: .leading, spacing: 8) {
            Text(words(names)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(0..<7, id: \.self) { n in
                    let day = (n + first) % 7
                    GridRow {
                        Text(names[day]).font(.caption).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
                        ForEach(0..<24, id: \.self) { h in
                            let v = hours.isEmpty ? 0 : hours[day][h]
                            RoundedRectangle(cornerRadius: 3).fill(v == 0 ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(Color.single.opacity(0.15 + 0.85 * (Double(v) / Double(most)).squareRoot())))
                                .frame(maxWidth: .infinity).frame(height: 20)
                                .overlay { if showsTable, v > 0 { Text(v.formatted(.number.notation(.compactName))).font(.system(size: 9)).foregroundStyle(.primary) } }
                                .onHover { inside in if inside { hovered = (day, h) } else if hovered?.day == day, hovered?.hour == h { hovered = nil } }
                                .accessibilityLabel("\(names[day]), \(hour(h))").accessibilityValue("\(v)")
                        }
                    }
                }
                GridRow {
                    Text("")
                    ForEach(0..<24, id: \.self) { h in Text(h % 6 == 0 ? hour(h) : "").font(.caption).foregroundStyle(.secondary).fixedSize().frame(maxWidth: .infinity, alignment: .leading).frame(width: 1, alignment: .leading) }
                }
            }
            HStack(spacing: 4) {
                Text("Less")
                ForEach([0.15, 0.4, 0.65, 0.85, 1], id: \.self) { RoundedRectangle(cornerRadius: 2).fill(Color.single.opacity($0)).frame(width: 14, height: 10) }
                Text("More")
            }
            .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private func hour(_ h: Int) -> String { Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())?.formatted(.dateTime.hour()) ?? "\(h)" }
    private func words(_ names: [String]) -> String {
        if let h = hovered, !hours.isEmpty { return "\(names[h.day]), \(hour(h.hour)): \(hours[h.day][h.hour].formatted())" }
        let all = hours.enumerated().flatMap { d, row in row.enumerated().map { (d, $0.offset, $0.element) } }
        return all.max { $0.2 < $1.2 }.map { "Busiest: \(names[$0.0]), \(hour($0.1))" } ?? ""
    }
}

private struct SpamCard: View {
    let trends: InsightsModel.Trends
    var body: some View {
        let parts = Insights.Kind.allCases.compactMap { k in trends.spam[k].map { "\($0.formatted()) \(k == .voicemail ? "voicemails" : k.title.lowercased())" } }
        Card(title: "Unwanted", note: "What you or your Mac marked as spam: \(parts.formatted(.list(type: .and))). It is left out of everything above.") {
            if !trends.areaCodes.isEmpty {
                let most = Double(trends.areaCodes[0].count)
                Text("Spam calls by area code. Callers often fake a number near yours.").font(.callout).foregroundStyle(.secondary)
                VStack(spacing: 2) {
                    ForEach(trends.areaCodes.prefix(6), id: \.code) { a in
                        HStack(spacing: 10) {
                            Text(a.code).monospacedDigit().frame(width: 40, alignment: .leading)
                            GeometryReader { g in
                                HStack(spacing: 8) {
                                    UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4).fill(.gray).frame(width: max(3, (g.size.width - 60) * Double(a.count) / most), height: 12)
                                    Text(a.count.formatted()).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                                }
                                .frame(maxHeight: .infinity)
                            }
                            .frame(height: 20)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
