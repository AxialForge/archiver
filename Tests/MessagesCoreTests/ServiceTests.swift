import XCTest
@testable import MessagesCore

/// All companies here are made up.
final class ServiceTests: XCTestCase {
    func testNames() {
        for (text, name) in [
            ("Your Example Bank verification code is 482913", "Example Bank"), ("482913 is your Shoply code. Don't share it.", "Shoply"),
            ("[Rideo] Your code is 4821", "Rideo"), ("<Rideo> 4821", "Rideo"), ("Northwind: your package has shipped", "Northwind"),
            ("Northwind Alert: a purchase of $20.11 was made", "Northwind"), ("Your Example Wireless bill of $84.20 is ready", "Example Wireless"),
            ("Use 3391 to log in to Fabrikam. Reply HELP for help", "Fabrikam"), ("Welcome to Tailspin Toys! Reply STOP to end", "Tailspin Toys"),
            ("G-204817 is your verification code.", "Google"), ("Your H&B order is ready", "H&B"), ("Contoso - Your visit is on Jan 6", "Contoso"),
            ("This is Lakeside Dental. Reply C to confirm", "Lakeside Dental"),
        ] { XCTAssertEqual(ServiceSender.name(in: text), name, text) }
        for text in ["Your verification code is 482913", "Security code: 9921", "Reminder: appointment Jan 6 at 8:15 AM. Reply C to confirm", "FINAL NOTICE: pay now", "Hi Maya: your table is ready",
                     "Your Verification Code is 48213", "Your package arrives today between 2 and 4 PM", "STOP", "", "482913", "Thanks! See you soon", "IMPORTANT: Your account"] {
            XCTAssertNil(ServiceSender.name(in: text), "\(text) gave \(ServiceSender.name(in: text) ?? "")")
        }
    }

    func testKinds() {
        for (text, kind) in [
            ("Your code is 48213", ServiceKind.codes), ("Shoply: 20% off everything today", .offers), ("$10 off your next order", .offers), ("Your package arrives today", .deliveries),
            ("Your order is ready for pickup", .deliveries), ("Reminder: appointment Jan 6 at 8:15 AM", .appointments), ("Your prescription is ready", .appointments),
            ("Your bill of $84.20 is ready", .money), ("A purchase of $12 was made with your card", .money), ("The library closes early", .other),
        ] { XCTAssertEqual(ServiceSender.kind([text]), kind, text) }
        XCTAssertEqual(ServiceSender.kind(["Your bill is ready", "Your bill is ready", "Your code is 4821"]), .money, "what it does most")
        XCTAssertEqual(ServiceSender.kind([]), .other)
    }

    func testSharedNumbersKeepAllNames() {
        let shared = ServiceSender.of(texts: ["Your Shoply code is 4821", "Your Rideo code is 1177", "Your SHOPLY code is 9912", "Your Shoply code is 5521"], signal: .security)
        XCTAssertEqual(shared, ServiceSender(kind: .codes, names: ["Shoply", "Rideo"]))
        XCTAssertEqual(shared.title, "Shoply, Rideo")
        XCTAssertEqual(ServiceSender(kind: .codes, names: ["A1", "B1", "C1", "D1"]).title, "A1, B1 +2")
        XCTAssertNil(ServiceSender(kind: .other, names: []).title)
        // One odd line in many is not a second company.
        XCTAssertEqual(ServiceSender.names(Array(repeating: "Shoply: new arrivals", count: 9) + ["Hurry: Big news"]), ["Shoply"])
        XCTAssertEqual(ServiceSender.names(Array(repeating: "Shoply: new arrivals", count: 9) + ["Winter Boots: back in stock"]), ["Shoply"])
    }

    func testLongTextsAreQuick() {
        let long = String(repeating: "Your Very Long Name Of Something And ", count: 400), start = Date()
        _ = ServiceSender.of(texts: Array(repeating: long, count: 40), signal: .service)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
}
