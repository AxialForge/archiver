import InsightsCore
import SwiftUI

struct NoticedView: View {
    let model: InsightsModel

    var body: some View {
        let all = model.noticed
        let open = all.filter { if case .unreturned = $0.reason { true } else { false } }
        let more = all.filter { if case .more = $0.reason { true } else { false } }
        let lost = all.filter { if case .lostTouch = $0.reason { true } else { false } }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if all.isEmpty { ContentUnavailableView("Nothing stands out", systemImage: "checkmark.circle", description: Text("No unreturned calls, no sudden changes, and no one you lost touch with.")).frame(minHeight: 320) }
                group("Not returned yet", "Missed calls and voicemails from the last \(Int(Insights.unreturnedDays)) days that you have not answered with a call or a text from this Mac's history.", open)
                group("More than usual", "At least three times as much contact in the last 30 days as in a usual month.", more)
                group("Lost touch", "People from your contacts you were in touch with often, both ways, and not at all for half a year.", lost)
            }
            .padding(24).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Worth Noticing").navigationSubtitle("")
    }

    @ViewBuilder private func group(_ title: String, _ note: String, _ items: [Insights.Noticed]) -> some View {
        if !items.isEmpty {
            Card(title: title, note: note) {
                VStack(spacing: 0) {
                    ForEach(items.prefix(25)) { n in
                        Button { model.show(n.person) } label: { row(n) }.buttonStyle(.plain)
                        if n.id != items.prefix(25).last?.id { Divider() }
                    }
                }
            }
        }
    }

    private func row(_ n: Insights.Noticed) -> Row {
        switch n.reason {
        case .unreturned(let kind): Row(symbol: kind == .voicemail ? "recordingtape" : "phone.down.fill", color: kind.color, text: n.person.name, detail: kind == .voicemail ? "Left a voicemail" : "Missed call", date: n.date)
        case .more(let now, let usual): Row(symbol: "arrow.up.right", color: .single, text: n.person.name, detail: "\(now) in 30 days, usually \(usual < 1 ? "less than 1" : usual.formatted(.number.precision(.fractionLength(0))))", date: n.date, isDay: true)
        case .lostTouch(let before): Row(symbol: "moon.zzz", color: .secondary, text: n.person.name, detail: "\(before.formatted()) contacts before that", date: n.date, isDay: true)
        }
    }
}
