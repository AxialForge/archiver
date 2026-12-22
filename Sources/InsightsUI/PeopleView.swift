import ArchiverKit
import Charts
import InsightsCore
import SwiftUI

struct PeopleView: View {
    @Bindable var model: InsightsModel

    var body: some View {
        HSplitView {
            List(selection: $model.selection) {
                ForEach(model.shownPeople) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(r.person.name).fontWeight(.semibold).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(Words.day(r.last)).font(.callout).foregroundStyle(.secondary)
                        }
                        Text(summary(r.totals)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.vertical, 3).tag(r.id)
                }
            }
            .overlay { if model.shownPeople.isEmpty { ContentUnavailableView.search(text: model.query) } }
            .frame(minWidth: 260, idealWidth: 300, maxWidth: 400)
            Group {
                if let r = model.person { PersonView(model: model, ranked: r) } else {
                    ContentUnavailableView("No one selected", systemImage: "person.crop.circle", description: Text("Choose someone to see every message, call and voicemail in one timeline."))
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .searchable(text: $model.query, prompt: "Name, number or email")
        .navigationTitle("People").navigationSubtitle(Words.count(model.people.count, "person or number", "people and numbers"))
    }

    private func summary(_ t: Insights.Totals) -> String {
        [t.messages > 0 ? Words.count(t.messages, "message", "messages") : nil, t.calls > 0 ? Words.count(t.calls, "call", "calls") : nil, t.voicemails > 0 ? Words.count(t.voicemails, "voicemail", "voicemails") : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

private struct PersonView: View {
    let model: InsightsModel, ranked: Insights.Ranked
    @State private var isJoining = false
    @State private var shown = 200

    var body: some View {
        let p = ranked.person, t = ranked.totals
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.name).font(.title.bold()).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                        if p.isShared { Text("Several of your contacts have this number, so it is kept apart from all of them.").font(.callout).foregroundStyle(.secondary) }
                        ForEach(p.addresses, id: \.self) { a in
                            HStack(spacing: 6) {
                                Text(Words.address(a)).foregroundStyle(.secondary).textSelection(.enabled)
                                if p.addresses.count > 1 { Button("Not This Person") { model.setApart(a) }.buttonStyle(.link).font(.callout).help("Keeps this number or email apart, here only. Contacts is not changed.") }
                            }
                        }
                    }
                    Spacer()
                    if model.hasCorrections(p) { Button("Undo My Corrections") { model.undoCorrections(for: p) } }
                    Button("Same Person As…") { isJoining = true }.help("If someone is here twice, for example with a number that is on no contact card")
                }
                if let problem = model.problem { Text(problem).foregroundStyle(.orange) }
                HStack(spacing: 12) {
                    Tile(value: t.messages.formatted(), label: "Messages", detail: "\(t.sent.formatted()) from you")
                    Tile(value: t.calls.formatted(), label: "Calls", detail: t.callSeconds > 0 ? Words.length(t.callSeconds) : "No time on calls")
                    Tile(value: Words.day(ranked.last), label: "Last contact", detail: Words.count(t.voicemails, "voicemail", "voicemails"))
                }
                if let i = model.insights { Rhythm(insights: i, person: p) }
                if !model.mentions.isEmpty {
                    Card(title: "Notes with this name") {
                        ForEach(model.mentions) { n in
                            Button { model.open(.notes, nil, Int64(n.id.split(separator: " ").last ?? "") ?? 0) } label: { Row(symbol: n.symbol, color: .orange, text: n.text, detail: n.detail, date: n.date) }.buttonStyle(.plain)
                        }
                    }
                }
                Card(title: "Timeline") {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.timeline.prefix(shown)) { e in
                            Button { open(e) } label: { row(e) }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                    if model.timeline.count > shown { Button("Show Earlier") { shown += 500 } }
                }
            }
            .padding(20)
        }
        .id(p.id)
        .sheet(isPresented: $isJoining) { JoinSheet(model: model, person: p) }
    }

    private func open(_ e: Insights.Entry) {
        switch e.kind {
        case .message, .call: model.open(.messages, e.kind, e.ref)
        case .voicemail: model.open(.voicemail, e.kind, e.ref)
        case nil: model.open(.contacts, nil, e.ref)
        }
    }

    private func row(_ e: Insights.Entry) -> Row {
        switch e.line {
        case .messages(let r, let s):
            Row(symbol: "bubble.left.fill", color: Insights.Kind.message.color, text: Words.count(r + s, "message", "messages"), detail: r == 0 ? "All from you" : s == 0 ? "None from you" : "\(s) from you", date: e.date, isDay: true)
        case .call(let out, let answered, let seconds):
            Row(symbol: answered ? "phone.fill" : out ? "phone.arrow.up.right.fill" : "phone.down.fill", color: Insights.Kind.call.color,
                text: answered ? "Call, \(Words.length(seconds))" : out ? "No answer" : "Missed call", detail: out ? "You called" : "They called", date: e.date)
        case .voicemail(let words): Row(symbol: "recordingtape", color: Insights.Kind.voicemail.color, text: "Voicemail", detail: words ?? "No transcript", date: e.date)
        case .change(let text): Row(symbol: "person.text.rectangle", color: .brown, text: "Contact card", detail: text, date: e.date)
        }
    }
}

struct Row: View {
    let symbol: String, color: Color, text: String, detail: String, date: Date
    var isDay = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 22).accessibilityHidden(true)
            Text(text).fontWeight(.medium).fixedSize()
            Text(detail.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 8)
            Text(isDay ? Words.day(date) : date.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .padding(.vertical, 7).contentShape(.rect).accessibilityElement(children: .combine)
    }
}

/// All contact with one person, month by month, over everything that is known.
private struct Rhythm: View {
    let insights: Insights, person: Person
    @State private var months: [Insights.Bucket] = []
    @State private var hovered: Date?

    var body: some View {
        let chosen = hovered.flatMap { h in months.last { $0.start <= h } }
        Card(title: "Rhythm", note: chosen.map { "\(bucketName($0.start, .month)): \(Words.count($0.count, "contact", "contacts"))" } ?? "Messages, calls and voicemails together, per month.") {
            Chart(months) { b in
                BarMark(x: .value("Month", b.start, unit: .month), y: .value("Contacts", b.count), width: .fixed(min(24, max(2, 480 / Double(max(months.count, 1)) - 2)))).cornerRadius(3)
                    .foregroundStyle(Color.single.opacity(chosen == nil || chosen == b ? 1 : 0.45)).accessibilityLabel(bucketName(b.start, .month)).accessibilityValue("\(b.count)")
            }
            .chartXSelection(value: $hovered)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel() } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits), collisionResolution: .greedy) } }
            .frame(height: 110)
        }
        .task(id: person) {
            let insights = insights, person = person
            months = await Task.detached { insights.months(of: person) }.value
        }
    }
}

private struct JoinSheet: View {
    let model: InsightsModel, person: Person
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var chosen: String?

    var body: some View {
        let list = model.people.filter { $0.id != person.id && (query.isEmpty || $0.person.name.localizedStandardContains(query) || $0.person.addresses.contains { $0.localizedStandardContains(query) }) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Who is \(person.name)?").font(.title2.bold())
            Text("Their history becomes one, in Insights only. Contacts and your archives are not changed, and you can undo it.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            List(list.prefix(200), selection: $chosen) { r in
                VStack(alignment: .leading) { Text(r.person.name); Text(r.person.addresses.map(Words.address).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1) }.tag(r.id)
            }
            .frame(height: 260)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Same Person") {
                    if let other = list.first(where: { $0.id == chosen }) { model.join(person, with: other.person) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent).disabled(chosen == nil)
            }
        }
        .padding(20).frame(width: 460)
    }
}
