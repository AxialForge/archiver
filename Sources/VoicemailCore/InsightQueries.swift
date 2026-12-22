import ArchiverBase

extension Archive {
    public func insightFeed() throws -> InsightFeed {
        var f = InsightFeed()
        for v in try voicemails() {
            f.touches.append(.init(kind: .voicemail, isOutgoing: false, isSpam: v.mailbox == .spam, who: f.number(of: v.caller), at: v.receivedAt, length: Float(v.duration), ref: v.id))
            if let words = v.transcript { f.words[v.id] = words }
        }
        return f
    }
}
