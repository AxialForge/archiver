import ArchiverBase
import ArchiverKit
import Foundation
import InsightsCore
import Observation

/// Connects what the archives hand over. Everything here is in memory only, and gone when the app locks.
@MainActor @Observable
public final class InsightsModel {
    enum Section: String, CaseIterable, Identifiable {
        case trends = "Trends", people = "People", noticed = "Worth Noticing"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .trends: "chart.bar.xaxis"
            case .people: "person.2"
            case .noticed: "sparkles"
            }
        }
    }
    enum Period: String, CaseIterable, Identifiable {
        case quarter = "3 Months", year = "1 Year", five = "5 Years", all = "All"
        var id: Self { self }
        /// Whole weeks or months, this one included. A period that begins in the middle of a month would begin with a dip.
        func start(_ now: Date, _ c: Calendar) -> Date? {
            func back(_ n: Int, _ unit: Calendar.Component) -> Date? { c.date(byAdding: unit, value: -n, to: now).flatMap { c.dateInterval(of: unit, for: $0)?.start } }
            return switch self {
            case .quarter: back(12, .weekOfYear)
            case .year: back(11, .month)
            case .five: back(59, .month)
            case .all: nil
            }
        }
    }

    /// Everything the Trends screen draws for one period, worked out off the main thread.
    struct Trends: Sendable {
        var totals = Insights.Totals(), buckets: [Insights.Kind: [Insights.Bucket]] = [:], unit = Calendar.Component.month
        var ranked: [Insights.Ranked] = [], hours: [[Int]] = [], domain = Date()...Date()
        var spam: [Insights.Kind: Int] = [:], areaCodes: [(code: String, count: Int)] = []
        var isEmpty: Bool { totals.contacts == 0 }
    }

    private(set) var insights: Insights?
    private(set) var trends = Trends()
    private(set) var people: [Insights.Ranked] = []
    private(set) var noticed: [Insights.Noticed] = []
    private(set) var isLoading = false
    private(set) var problem: String?
    var section = Section.trends
    var period = Period.year { didSet { if period != oldValue { Task { await count() } } } }
    var query = ""
    var selection: String? { didSet { if selection != oldValue { Task { await loadPerson() } } } }
    private(set) var timeline: [Insights.Entry] = []
    private(set) var mentions: [LatestItem] = []
    private(set) var corrections = Corrections()
    /// Archives that exist but could not be read just now.
    private(set) var missing: [ArchiveKind] = []
    /// False if there are saved corrections that could not be read. Writing new ones would replace them.
    @ObservationIgnored private var knowsCorrections = false

    /// Set by the app: asks every archive that is open.
    @ObservationIgnored public var feeds: () async -> ([InsightFeed], missing: [ArchiveKind]) = { ([], []) }
    @ObservationIgnored public var notes: (String) async -> [LatestItem] = { _ in [] }
    @ObservationIgnored public var open: (ArchiveKind, InsightFeed.Kind?, Int64) -> Void = { _, _, _ in }
    @ObservationIgnored private var loaded: [InsightFeed] = []
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var round = 0

    @ObservationIgnored private let vault: SealedVault
    @ObservationIgnored private let file: URL

    public init() {
        let demo = StartOptions.current.demo
        vault = SealedVault(name: "insights", demo: demo)
        file = (demo ?? StartOptions.support).appendingPathComponent("Insights Corrections.sealed")
        // Read from the file each time, because the app may be locked while it backs up.
        KeyRing.extras["insights"] = (save: { [vault, file] in
            guard let key = try? vault.load(), let saved = SealedFile.read(Corrections.self, from: file, key: key) else { return nil }
            return try? JSONEncoder().encode(saved)
        }, restore: { [vault, file, weak self] data in
            guard !FileManager.default.fileExists(atPath: file.path), let saved = try? JSONDecoder().decode(Corrections.self, from: data), let key = try? vault.loadOrMake() else { return }
            try? SealedFile.write(saved, to: file, key: key)
            self?.forget()
        })
    }

    /// For the home screen: a few words, nothing to look up.
    public struct Highlight: Identifiable, Equatable { public let symbol: String, value: String, label: String; public var id: String { label } }
    public private(set) var highlights: [Highlight] = []

    private nonisolated static func highlights(_ i: Insights, _ noticed: [Insights.Noticed]) -> [Highlight] {
        let month = i.touches(since: i.now.addingTimeInterval(-30 * 86_400)), t = Insights.totals(month)
        var out: [Highlight] = []
        if t.messages > 0 { out.append(.init(symbol: "bubble.left.and.bubble.right", value: t.messages.formatted(), label: "messages in 30 days")) }
        if let top = i.ranked(month).first(where: { $0.person.isContact && !$0.person.isCompany }) { out.append(.init(symbol: "person.crop.circle", value: top.person.name, label: "most contact lately")) }
        let open = noticed.count { if case .unreturned = $0.reason { true } else { false } }
        if open > 0 { out.append(.init(symbol: "phone.arrow.up.right", value: open.formatted(), label: open == 1 ? "call to return" : "calls to return")) }
        else if t.callSeconds > 0 { out.append(.init(symbol: "phone", value: Words.length(t.callSeconds), label: "on calls in 30 days")) }
        return out
    }

    // MARK: Loading and forgetting

    public func load(force: Bool = false) async {
        guard !isLoading, force || insights == nil || loadedAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true else { return }
        isLoading = true
        let mine = round
        if !knowsCorrections { loadCorrections() }
        let (fresh, missing) = await feeds()
        // It may have locked while reading.
        guard mine == round else { return }
        (loaded, loadedAt, self.missing) = (fresh, Date(), missing)
        await match()
        isLoading = false
    }

    public func forget() {
        round += 1
        (insights, trends, people, noticed, timeline, mentions, loaded, loadedAt, corrections, query, selection, isLoading, problem) = (nil, Trends(), [], [], [], [], [], nil, Corrections(), "", nil, false, nil)
        (missing, knowsCorrections, highlights) = ([], false, [])
    }

    private func loadCorrections() {
        guard FileManager.default.fileExists(atPath: file.path) else { knowsCorrections = true; return }
        guard let key = try? vault.load(), let saved = SealedFile.read(Corrections.self, from: file, key: key) else {
            problem = "Your earlier corrections could not be read, so they are not used right now, and new ones cannot be made. Choose Read Again to retry."
            return
        }
        (corrections, knowsCorrections, problem) = (saved, true, nil)
    }

    private func match() async {
        let feeds = loaded, corrections = corrections, mine = round
        let (made, people, noticed, highlights) = await Task.detached(priority: .userInitiated) {
            let i = Insights(feeds, corrections: corrections, format: Words.address)
            let noticed = i.noticed()
            return (i, i.ranked(i.touches(since: nil)), noticed, Self.highlights(i, noticed))
        }.value
        guard mine == round else { return }
        (insights, self.people, self.noticed, self.highlights) = (made, people, noticed, highlights)
        if let selection, !people.contains(where: { $0.id == selection }) { self.selection = nil }
        await count()
        await loadPerson()
    }

    private func count() async {
        guard let insights else { return }
        let period = period, mine = round, addresses = loaded.flatMap { f in f.touches.compactMap { t in t.kind == .call && t.who >= 0 && f.spam.contains(f.addresses[Int(t.who)]) ? (t.ref, f.addresses[Int(t.who)]) : nil } }
        let made = await Task.detached(priority: .userInitiated) { () -> Trends in
            let c = insights.calendar, start = period.start(insights.now, c), first = insights.begins.values.min() ?? insights.now
            let list = insights.touches(since: start), junk = insights.touches(since: start, spam: true)
            var t = Trends()
            t.unit = period == .quarter ? .weekOfYear : period == .all && insights.now.timeIntervalSince(first) > 6 * 365 * 86_400 ? .year : .month
            t.totals = Insights.totals(list)
            for k in Insights.Kind.allCases { t.buckets[k] = insights.buckets(list, k, by: t.unit, since: start) }
            t.ranked = insights.ranked(list)
            t.hours = insights.hours(list)
            let from = c.dateInterval(of: t.unit, for: max(start ?? first, first))?.start ?? first
            t.domain = from...(c.dateInterval(of: t.unit, for: insights.now)?.end ?? insights.now)
            for j in junk { t.spam[j.kind, default: 0] += 1 }
            let numbers = Dictionary(addresses, uniquingKeysWith: { a, _ in a })
            t.areaCodes = insights.spamAreaCodes(junk) { $0.kind == .call ? numbers[$0.ref] : nil }
            return t
        }.value
        if mine == round, period == self.period { trends = made }
    }

    // MARK: One person

    var person: Insights.Ranked? { selection.flatMap { id in people.first { $0.id == id } } }
    var shownPeople: [Insights.Ranked] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return people }
        let digits = q.contains(where: \.isLetter) ? "" : q.filter(\.isNumber)
        return people.filter { r in r.person.name.localizedStandardContains(q) || r.person.addresses.contains { $0.localizedStandardContains(q) || digits.count > 2 && $0.filter(\.isNumber).contains(digits) } }
    }

    private func loadPerson() async {
        guard let insights, let person = person?.person else { (timeline, mentions) = ([], []); return }
        let entries = await Task.detached(priority: .userInitiated) { insights.timeline(of: person) }.value
        guard selection == person.id else { return }
        timeline = entries
        mentions = []
        // Only a full name. "Sam" is in too many notes.
        guard person.isContact, !person.isShared, person.name.split(separator: " ").count > 1 else { return }
        let found = await notes(person.name)
        if selection == person.id { mentions = found }
    }

    func show(_ person: Person) {
        query = ""
        section = .people
        selection = person.id
    }

    // MARK: Corrections

    func setApart(_ address: String) { change { $0.setApart(address) } }
    func join(_ person: Person, with other: Person) { change { $0.join(person.addresses, with: other.addresses) } }
    func undoCorrections(for person: Person) { change { $0.undo(for: person.addresses) } }
    func hasCorrections(_ person: Person) -> Bool { corrections.concerns(person.addresses) }

    private func change(_ body: (inout Corrections) -> Void) {
        guard knowsCorrections else { return loadCorrections() }
        body(&corrections)
        changed()
    }

    private func changed() {
        do { problem = nil; try SealedFile.write(corrections, to: file, key: vault.loadOrMake()) } catch { problem = "The correction could not be saved. It lasts until the app locks." }
        let keep = person?.person.addresses.first.map(AddressKey.of)
        Task {
            await match()
            // Follow the person, whose match may have a new name now.
            if let i = keep, let p = insights?.people, let at = p.index(of: i) { selection = p.all[at].id }
        }
    }
}

enum Words {
    static func address(_ s: String) -> String {
        let d = s.filter(\.isNumber)
        guard !s.contains("@"), !s.contains(where: \.isLetter), d.count == 10 && !s.hasPrefix("+") || d.count == 11 && d.hasPrefix("1") else { return s }
        let n = Array(d.suffix(10))
        return "(\(String(n[0..<3]))) \(String(n[3..<6]))-\(String(n[6...]))"
    }
    static func length(_ seconds: Double) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 3600 ? [.minutes, .seconds] : [.hours, .minutes]
        return Duration.seconds(seconds.rounded()).formatted(.units(allowed: units, width: .abbreviated, maximumUnitCount: 2))
    }
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }
    static func day(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .omitted) }
}
