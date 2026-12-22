import Contacts
import Foundation

/// Reads Contacts through Apple's framework, never writes. Only the app uses it: tests must not, or macOS asks for permission.
public struct AppleContacts: ContactsSource {
    public init() {}

    public static var isAllowed: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }
    public static var isUndecided: Bool { CNContactStore.authorizationStatus(for: .contacts) == .notDetermined }
    public static func askPermission() async -> Bool { (try? await CNContactStore().requestAccess(for: .contacts)) ?? false }

    /// Everything except the note, which Apple allows only with a special entitlement. Asking for it without one fails the whole reading.
    private static let keys: [CNKeyDescriptor] = [
        CNContactIdentifierKey, CNContactTypeKey, CNContactNamePrefixKey, CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey, CNContactPreviousFamilyNameKey,
        CNContactNameSuffixKey, CNContactNicknameKey, CNContactPhoneticGivenNameKey, CNContactPhoneticMiddleNameKey, CNContactPhoneticFamilyNameKey, CNContactOrganizationNameKey,
        CNContactPhoneticOrganizationNameKey, CNContactDepartmentNameKey, CNContactJobTitleKey, CNContactBirthdayKey, CNContactNonGregorianBirthdayKey, CNContactPhoneNumbersKey,
        CNContactEmailAddressesKey, CNContactPostalAddressesKey, CNContactUrlAddressesKey, CNContactDatesKey, CNContactRelationsKey, CNContactSocialProfilesKey,
        CNContactInstantMessageAddressesKey, CNContactImageDataAvailableKey, CNContactImageDataKey, CNContactThumbnailImageDataKey,
    ].map { $0 as NSString }

    public func snapshot(photo: (Data) throws -> String) throws -> Snapshot {
        guard Self.isAllowed else { throw ArchiveError.noPermission }
        let store = CNContactStore(), only = [CNContactIdentifierKey as NSString] as [CNKeyDescriptor]
        let containers = try store.containers(matching: nil)

        var account: [String: String] = [:]
        for c in containers {
            let request = CNContactFetchRequest(keysToFetch: only)
            request.unifyResults = false
            request.predicate = CNContact.predicateForContactsInContainer(withIdentifier: c.identifier)
            try store.enumerateContacts(with: request) { contact, _ in account[contact.identifier] = c.identifier }
        }

        // The separate cards of each account, not the combined ones Contacts shows.
        var cards: [Snapshot.Card] = [], problem: Error?
        let request = CNContactFetchRequest(keysToFetch: Self.keys)
        request.unifyResults = false
        try store.enumerateContacts(with: request) { contact, stop in
            do {
                var content = CardContent(contact)
                if let data = contact.imageData ?? contact.thumbnailImageData, !data.isEmpty { content.photo = try photo(data) } else if contact.imageDataAvailable { content.photoNotLoaded = true }
                cards.append(Snapshot.Card(id: contact.identifier, account: account[contact.identifier], content: content))
            } catch { problem = error; stop.pointee = true }
        }
        if let problem { throw problem }

        // Which of them Contacts shows as one person.
        var combined = Set<String>()
        try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: only)) { contact, _ in combined.insert(contact.identifier) }
        for i in cards.indices where !combined.contains(cards[i].id) {
            if let whole = try? store.unifiedContact(withIdentifier: cards[i].id, keysToFetch: only) { cards[i].group = whole.identifier }
        }

        // Permission or an account can go away halfway through. Half a reading must never count.
        guard Self.isAllowed else { throw ArchiveError.noPermission }
        let after = try store.containers(matching: nil)
        guard Set(after.map(\.identifier)) == Set(containers.map(\.identifier)) else { throw ArchiveError.contactsBusy }
        return Snapshot(accounts: containers.map { Snapshot.Account(id: $0.identifier, name: Self.name(of: $0)) }, cards: cards)
    }

    private static func name(of c: CNContainer) -> String {
        // Internet accounts are often just called "Card".
        if !c.name.isEmpty, c.name != "Card" { return c.name }
        switch c.type {
        case .local: return "On My Mac"
        case .exchange: return "Exchange"
        case .cardDAV: return "Internet account"
        default: return "Other account"
        }
    }
}

extension CardContent {
    /// Everything but the photo.
    init(_ c: CNContact) {
        func day(_ d: DateComponents?) -> String {
            guard let d, let month = d.month, let day = d.day else { return "" }
            // Without a year, Apple leaves it out or sets it to "undefined", a huge number.
            if let y = d.year, (1...9999).contains(y), y != 1604 { return String(format: "%04d-%02d-%02d", y, month, day) }
            return String(format: "--%02d-%02d", month, day)
        }
        var other = ""
        if let d = c.nonGregorianBirthday, let month = d.month, let day = d.day {
            let name = d.calendar.map { "\($0.identifier)" } ?? "other"
            other = "\(name) " + [d.era.map { "\($0)" }, d.year.flatMap { (1...9999).contains($0) ? "\($0)" : nil }, String(format: "%02d", month) + (d.isLeapMonth == true ? "L" : ""), String(format: "%02d", day)].compactMap { $0 }.joined(separator: "-")
        }
        var entries: [Entry] = []
        entries += c.phoneNumbers.map { Entry(.phone, $0.label ?? "", $0.value.stringValue) }
        entries += c.emailAddresses.map { Entry(.email, $0.label ?? "", $0.value as String) }
        entries += c.postalAddresses.map { l in
            let a = l.value
            return Entry(.address, l.label ?? "", parts: [.street: a.street, .subLocality: a.subLocality, .city: a.city, .subAdministrativeArea: a.subAdministrativeArea, .state: a.state,
                                                         .postalCode: a.postalCode, .country: a.country, .isoCountry: a.isoCountryCode])
        }
        entries += c.urlAddresses.map { Entry(.url, $0.label ?? "", $0.value as String) }
        entries += c.dates.map { Entry(.date, $0.label ?? "", day($0.value as DateComponents)) }
        entries += c.contactRelations.map { Entry(.relation, $0.label ?? "", $0.value.name) }
        entries += c.socialProfiles.map { Entry(.social, $0.label ?? "", parts: [.service: $0.value.service, .user: $0.value.username, .link: $0.value.urlString, .userID: $0.value.userIdentifier]) }
        entries += c.instantMessageAddresses.map { Entry(.chat, $0.label ?? "", parts: [.service: $0.value.service, .user: $0.value.username]) }
        self.init(isCompany: c.contactType == .organization, texts: [
            .prefix: c.namePrefix, .given: c.givenName, .middle: c.middleName, .family: c.familyName, .previousFamily: c.previousFamilyName, .suffix: c.nameSuffix, .nickname: c.nickname,
            .phoneticGiven: c.phoneticGivenName, .phoneticMiddle: c.phoneticMiddleName, .phoneticFamily: c.phoneticFamilyName, .organization: c.organizationName,
            .phoneticOrganization: c.phoneticOrganizationName, .department: c.departmentName, .jobTitle: c.jobTitle, .birthday: day(c.birthday), .otherBirthday: other,
        ], entries: entries)
    }
}
