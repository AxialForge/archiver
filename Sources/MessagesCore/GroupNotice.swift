import Foundation

extension Archive.Message {
    /// What happened to the conversation, for rows that nobody wrote: a new name, or people who came and went.
    /// Nil for ordinary messages. `label` turns a number or email into a name.
    /// The numbers are Apple's and undocumented. Unknown ones get a neutral sentence, never a guess.
    public func notice(label: (String) -> String) -> String? {
        guard itemType != 0 else { return nil }
        let who = isFromMe ? "You" : sender.map(label) ?? "Someone", other = otherPerson.map(label) ?? "someone"
        switch (itemType, groupAction) {
        case (1, 0): return "\(who) added \(other)"
        case (1, 1): return "\(who) removed \(other)"
        case (2, _): return groupTitle.map { "\(who) named the conversation “\($0)”" } ?? "\(who) removed the conversation’s name"
        case (3, 0): return "\(who) left the conversation"
        case (3, 1): return "\(who) changed the group photo"
        case (3, 2): return "\(who) removed the group photo"
        default: return groupTitle.map { "Conversation named “\($0)”" } ?? "Conversation changed"
        }
    }
}
