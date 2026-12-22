import ArchiverBase
import Foundation
@testable import MessagesCore
import Testing

@Suite struct FeedTests {
    @Test func theSharedAddressRuleIsThatOfTheEngines() {
        for a in ["+1 (216) 555-0142", "2165550142", "+447700900123", "72955", "AMAZON", "Anna@Example.com", "", "+", "911"] { #expect(AddressKey.of(a) == MessagesCore.Archive.senderKey(a), "\(a)") }
    }
}
