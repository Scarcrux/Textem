import CryptoKit
import Foundation

@MainActor struct ConversationMute {
    static let shared = ConversationMute(defaults: .standard)
    let defaults: UserDefaults
    private let key = "conversationMuteExpiry"

    private func identifier(_ account: UUID, _ conversation: String) -> String {
        let data = Data("\(account.uuidString):\(conversation)".utf8)
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }

    func mute(_ account: UUID, _ conversation: String, now: Date = .now) {
        var entries = (defaults.dictionary(forKey: key) as? [String: Date] ?? [:]).filter { $0.value > now }
        entries[identifier(account, conversation)] = now.addingTimeInterval(3600)
        defaults.set(entries, forKey: key)
    }

    func contains(_ account: UUID, _ conversation: String, now: Date = .now) -> Bool {
        guard let expiry = defaults.dictionary(forKey: key)?[identifier(account, conversation)] as? Date else { return false }
        return expiry > now
    }
}
