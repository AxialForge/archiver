import AppKit
import NotesTestSupport
import AVFoundation

/// Made-up notes and recordings that look like a real person's.
enum Demo {
    static let picture = "public.png", tag = "com.apple.notes.inlinetextattachment.hashtag"

    static func build(at home: URL) throws {
        try? FileManager.default.removeItem(at: home.appendingPathComponent("Library")) // made by an earlier demo
        let f = try Fixture(at: home)
        f.clock = Date().timeIntervalSinceReferenceDate - 20 * 86_400
        for name in ["Trips", "Recipes", "Work", "TrashFolder"] { try f.folder(name) }
        try f.folder("Norway", in: "Trips")

        try f.note("cabin", cabin(1), in: "Norway", pinned: true)
        try f.file("photo", picture, on: "cabin", name: "Cabin by the lake.png", data: draw(.systemTeal, "Cabin by the lake"), found: "lakeside cabin 14")
        try f.table("costs", on: "cabin", [["What", "Cost", "Paid by"], ["Cabin, 4 nights", "480", "Ann"], ["Car", "210", "Ben"], ["Food", "150", ""]])
        try f.tag("t1", on: "cabin", "#summer")
        try f.note("soup", soup(1), in: "Recipes")
        try f.note("meeting", [.title("Garden club meeting"), .heading("Agenda"), .number("Welcome"), .number("Spring planting"), .number("Seeds to order", indent: 1), .number("Who waters what", indent: 1), .number("Open questions"),
                               .heading("Notes"), .text("Rosa will ask the "), .text("town office", bold: true), .line(" about the water tap."), .text("Plan: "), .text("example.com/garden", link: "https://example.com/garden"), .line("")], in: "Work")
        try f.note("lease", [.title("Garden lease"), .line("Signed copy, scanned."), .attachment("scan", "com.apple.notes.gallery"), .line("")], in: "Work")
        try f.scan("scan", on: "lease", pages: (1...3).map { ("page\($0)", draw(.systemGray, "Lease, page \($0)", size: CGSize(width: 600, height: 800))) }, title: "Lease scan")
        try f.note("sketch", [.title("Shed idea"), .attachment("draw", "com.apple.paper"), .line(""), .line("Door on the left?")], in: "Work")
        try f.drawing("draw", on: "sketch", picture: draw(.systemOrange, "Shed"))
        try f.note("locked", [.title("x")])
        try f.lock("locked", title: "Passport details")
        try f.note("gift", [.title("Gift ideas"), .bullet("A kite for Leo"), .bullet("Tea for Mum")])
        try f.note("wait", [.title("Reading list"), .task("The Long Walk", done: true), .task("Small Gardens"), .attachment("cover", "public.jpeg"), .line("")])
        try f.file("cover", "public.jpeg", on: "wait", name: "cover.jpg", data: nil)
        for (i, name) in ["Paint for the fence", "Bike service", "Phone plan", "Birthday party", "Window measurements", "Books to return"].enumerated() {
            try f.note("s\(i)", [.title(name), .line("A few words about it, number \(i + 1).")])
        }
        try f.memo("song", name: "Melody for the chorus", seconds: 6, audio: sound(6, 330), folder: "Music")
        try f.memo("talk", name: "Talk about bees", seconds: 4, audio: sound(4, 220))
        try f.memo("later", name: "Interview with Rosa", seconds: 95, audio: nil)
    }

    static func edit(at home: URL, step: Int) throws {
        let f = try Fixture(existing: home)
        f.clock = Date().timeIntervalSinceReferenceDate - Double(4 - step) * 86_400
        try f.edit("cabin", cabin(step + 1))
        switch step {
        case 1:
            try f.edit("soup", soup(2))
            try f.set("costs", "ZMERGEABLEDATA1", .blob(AppleData.table([["What", "Cost", "Paid by"], ["Cabin, 4 nights", "480", "Ann"], ["Car", "265", "Ben"], ["Food", "150", "Leo"]])))
            try f.setMemo("song", "ZENCRYPTEDTITLE", .text("Chorus, second try"))
        case 2:
            try f.move("gift", to: "TrashFolder")
            try f.redraw("draw", picture: draw(.systemGreen, "Shed with a window"), generation: "2")
            try sound(3, 330).write(to: f.recordings.appendingPathComponent("song.m4a"))
            try f.setMemo("song", "ZDURATION", .real(3))
        default:
            try f.remove("s3")
            try f.touch("s1")
            try f.setMemo("talk", "ZEVICTIONDATE", .real(f.clock))
        }
    }

    private static func cabin(_ version: Int) -> [AppleData.Piece] {
        let packing: [AppleData.Piece] = [.task("Rain jackets", done: version > 1), .task("Camp stove", done: version > 3), version > 2 ? .task("Two warm sleeping bags") : .task("Sleeping bags")] + (version > 1 ? [.task("Map of the trails")] : [])
        return [.title("Cabin weekend"), version > 1 ? .line("We leave on Friday at 7, not at 9. Bring the small cooler.") : .line("We leave on Friday at 9. Bring the cooler."),
                .heading("Packing")] + packing + [.heading("Costs"), .attachment("costs", "com.apple.notes.table"), .line("")]
            + (version < 4 ? [.line("Ask Ben about the boat.")] : []) + [.attachment("photo", picture), .line(""), .text("Tags: "), .attachment("t1", tag), .line("")]
    }
    private static func soup(_ version: Int) -> [AppleData.Piece] {
        [.title("Lentil soup"), .bullet("300 g red lentils"), version > 1 ? .bullet("2 onions, chopped") : .bullet("1 onion"), .bullet("Cumin"), .heading("Steps"), .number("Fry the onion."), .number("Add water and lentils."), version > 1 ? .number("Simmer for 25 minutes.") : .number("Simmer for 40 minutes.")]
    }

    private static func draw(_ color: NSColor, _ text: String, size: CGSize = CGSize(width: 900, height: 560)) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: color.blended(withFraction: 0.5, of: .white)!, ending: color)!.draw(in: CGRect(origin: .zero, size: size), angle: -90)
        text.draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private static func sound(_ seconds: Double, _ pitch: Double) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(seconds * 44_100))!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = Float(0.1 * sin(Double(i) / 44_100 * pitch * 2 * .pi)) }
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }
}
