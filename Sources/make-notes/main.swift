import NotesTestSupport
import Foundation

// make-fixture <folder> demo      a small made-up home for looking at the app
// make-fixture <folder> edit <n>  changes it, as if the user had worked in Notes. n is 1, 2 or 3
// make-fixture <folder> <number>  that many notes, for speed
let a = CommandLine.arguments
guard a.count > 2 else { print("Usage: make-fixture <folder> demo | edit <1-3> | <number of notes>"); exit(1) }
let home = URL(fileURLWithPath: a[1])
switch a[2] {
case "demo": try Demo.build(at: home)
case "edit": try Demo.edit(at: home, step: Int(a.count > 3 ? a[3] : "1") ?? 1)
default:
    let f = try Fixture(at: home), words = "river lamp stone quiet garden train paper winter apple window market bridge".split(separator: " ")
    try f.notes.execute("BEGIN")
    for i in 0..<(Int(a[2]) ?? 100) {
        let lines = (0..<30).map { n in AppleData.Piece.line((0..<12).map { String(words[(i * 7 + n * 5 + $0 * $0) % words.count]) }.joined(separator: " ") + " \(i)-\(n)") }
        try f.note("n\(i)", [.title("Note number \(i)")] + lines + (i % 10 == 0 ? [.attachment("p\(i)", "public.jpeg"), .line("")] : []))
        if i % 10 == 0 { try f.file("p\(i)", "public.jpeg", on: "n\(i)", name: "p.jpg", data: Data((0..<60_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 8 ^ i) })) }
    }
    try f.notes.execute("COMMIT")
    for i in 0..<20 { try f.memo("m\(i)", name: "Memo \(i)", seconds: 5, audio: Data(repeating: UInt8(i), count: 400_000)) }
}
