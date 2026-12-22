import Contacts
@testable import ContactsCore
import Foundation
import Testing

/// These make contact objects in memory. None of them opens the contact store, so macOS never asks for permission.
@Suite struct AppleFormatTests {
    private func full() -> CNMutableContact {
        let c = CNMutableContact()
        (c.namePrefix, c.givenName, c.middleName, c.familyName, c.nameSuffix, c.nickname) = ("Dr.", "Zoë", "Q", "Example, Jr; \\ x", "III", "Zo")
        (c.previousFamilyName, c.phoneticGivenName, c.organizationName, c.departmentName, c.jobTitle) = ("Before", "Zo-ee", "Example; Inc.", "Sales, East", "Baker")
        c.birthday = DateComponents(year: 1980, month: 3, day: 5)
        c.phoneNumbers = [.init(label: CNLabelPhoneNumberMobile, value: .init(stringValue: "(216) 555-0142")), .init(label: "Boat", value: .init(stringValue: "216-555-0143,5"))]
        c.emailAddresses = [.init(label: CNLabelWork, value: "zoe@example.com")]
        let a = CNMutablePostalAddress()
        (a.street, a.city, a.state, a.postalCode, a.country, a.isoCountryCode) = ("1 Main St\nApt 2", "Springfield", "OH", "44101", "USA", "us")
        c.postalAddresses = [.init(label: CNLabelHome, value: a)]
        c.urlAddresses = [.init(label: CNLabelURLAddressHomePage, value: "https://example.com/a,b;c")]
        c.dates = [.init(label: CNLabelDateAnniversary, value: DateComponents(month: 6, day: 7) as NSDateComponents)]
        c.contactRelations = [.init(label: CNLabelContactRelationMother, value: .init(name: "Mia Example"))]
        c.socialProfiles = [.init(label: nil, value: .init(urlString: "https://twitter.com/zoe", username: "zoe", userIdentifier: nil, service: CNSocialProfileServiceTwitter))]
        c.instantMessageAddresses = [.init(label: CNLabelHome, value: .init(username: "zoe99", service: "Jabber"))]
        return c
    }

    @Test func everyFieldIsRead() {
        let c = CardContent(full())
        #expect(c[.birthday] == "1980-03-05" && c[.previousFamily] == "Before" && c[.department] == "Sales, East")
        #expect(Set(c.entries.map(\.kind)) == Set(CardContent.Entry.Kind.allCases))
        #expect(c.entries.map(\.title) == ["Mobile number", "Boat number", "Work email", "Home address", "Home page", "Anniversary", "Mother", "Twitter profile", "Jabber name"])
        #expect(c.entries.first { $0.kind == .date }?.value == "--06-07")
    }

    @Test func appleReadsTheVCardBack() throws {
        let c = CardContent(full()), photo = picture(0.3, size: 60)
        let file = VCard.file(c, photo: photo)
        #expect(String(decoding: file, as: UTF8.self).components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        let back = try #require(try CNContactVCardSerialization.contacts(with: file).first)
        #expect(back.imageData == photo)
        let changes = CardContent(back).changes(from: c).map(\.text)
        #expect(changes == [], "\(changes)")
    }

    @Test func companyAndBirthdayWithoutYear() throws {
        let c = CardContent(isCompany: true, texts: [.organization: "Example Inc.", .birthday: "--02-29"])
        let back = CardContent(try #require(try CNContactVCardSerialization.contacts(with: VCard.file(c)).first))
        #expect(back.changes(from: c).map(\.text) == [])
        #expect(back.displayName == "Example Inc.")
    }

    @Test func aHostileNameCannotLeaveTheFolderOrAddFields() throws {
        let c = CardContent(texts: [.given: "../../x\nTEL:911"])
        #expect(!VCard.fileName(c, date: "2026-03-05").contains("/"))
        #expect(CardContent(try #require(try CNContactVCardSerialization.contacts(with: VCard.file(c)).first)).entries.isEmpty)
    }
}
