import AppKit
import ArchiverBase
import ArchiverKit
import InsightsCore
import SwiftUI

public struct InsightsView: View {
    @Bindable private var model: InsightsModel
    public init(_ model: InsightsModel) { self.model = model }

    public var body: some View {
        NavigationSplitView {
            List(selection: Binding { model.section } set: { if let s = $0 { model.section = s } }) {
                ForEach(InsightsModel.Section.allCases) { s in Label(s.rawValue, systemImage: s.symbol).badge(s == .noticed ? model.noticed.count : 0).tag(s) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { Coverage(model: model) }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            if let insights = model.insights {
                if insights.touches.isEmpty {
                    ContentUnavailableView(model.missing.isEmpty ? "Nothing to connect yet" : "Your archives could not be read", systemImage: "point.3.connected.trianglepath.dotted", description: Text(!model.missing.isEmpty ? "Open \(model.missing.map(\.title).formatted(.list(type: .and))) from the home screen to see why." : "Insights reads the Messages, Voicemail, Contacts and Notes archives. Set up at least Messages or Voicemail first."))
                } else {
                    switch model.section {
                    case .trends: TrendsView(model: model)
                    case .people: PeopleView(model: model)
                    case .noticed: NoticedView(model: model)
                    }
                }
            } else { ProgressView("Connecting your archives…") }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await model.load(force: true) } } label: { if model.isLoading { ProgressView().controlSize(.small) } else { Label("Read Again", systemImage: "arrow.clockwise") } }
                    .disabled(model.isLoading).help("Read the archives again")
            }
        }
    }
}

/// How far back each archive goes. Without this, the start of an archive looks like the start of a friendship.
private struct Coverage: View {
    let model: InsightsModel
    var body: some View {
        if let begins = model.insights?.begins, !begins.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Divider().padding(.bottom, 6)
                if !model.missing.isEmpty { Text("Incomplete: \(model.missing.map(\.title).formatted(.list(type: .and))) could not be read.").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4) }
                Text("What is known").fontWeight(.semibold)
                ForEach(Insights.Kind.allCases, id: \.self) { k in if let d = begins[k] { Text("\(k.title) since \(d.formatted(.dateTime.month(.abbreviated).year()))").foregroundStyle(.secondary) } }
            }
            .font(.callout).padding(.horizontal, 16).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
            .help("Before these dates nothing is archived. That does not mean nothing happened.")
        }
    }
}

extension Insights.Kind {
    var title: String {
        switch self {
        case .message: "Messages"
        case .call: "Calls"
        case .voicemail: "Voicemail"
        }
    }
    /// A checked set of three: they stay apart with every kind of color vision, on light and on dark.
    var color: Color {
        switch self {
        case .message: .chart(light: 0x00B894, dark: 0x00A888)
        case .call: .chart(light: 0xF47230, dark: 0xE76624)
        case .voicemail: .chart(light: 0x257DE0, dark: 0x338CED)
        }
    }
    var symbol: String {
        switch self {
        case .message: "bubble.left.fill"
        case .call: "phone.fill"
        case .voicemail: "recordingtape"
        }
    }
}

extension Color {
    static func chart(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) {
            let v = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    /// For one measure without a kind of its own.
    static let single = Color.chart(light: 0x257DE0, dark: 0x338CED)
}

struct Card<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                if let note { Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            content
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }
}

struct Tile: View {
    let value: String, label: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title.bold()).lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}
