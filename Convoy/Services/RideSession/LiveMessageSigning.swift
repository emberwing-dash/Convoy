// LiveMessageSigning.swift — proves who sent a live message.
//
// Realtime checks that a sender is ON the ride, not WHICH rider they are. So each phone signs what it
// sends with a key made for this app launch; the server hands out the matching public key per account
// (registered under the signed-in user). Receivers check the signature against the key the server gave for
// that rider: a member can't send a position in someone else's name, or reuse a message on another ride.
import Foundation
import CryptoKit

nonisolated struct SignedLiveMessage: Codable, Sendable, Equatable {
    /// Sender's account id.
    let s: UUID
    /// The message itself (JSON text). Signed exactly as sent, so there is nothing to re-order or re-format.
    let d: String
    /// Signature, base64.
    let g: String
}

nonisolated struct LiveSigner: Sendable {
    private let key: Curve25519.Signing.PrivateKey
    let publicKey: String

    init() { key = .init(); publicKey = key.publicKey.rawRepresentation.base64EncodedString() }

    func seal<T: Encodable>(_ message: T, from sender: UUID, event: String, rideId: UUID, epoch: Int) -> SignedLiveMessage? {
        guard let data = try? JSONEncoder().encode(message), let text = String(data: data, encoding: .utf8),
              let sig = try? key.signature(for: Self.bytes(text, event: event, rideId: rideId, epoch: epoch)) else { return nil }
        return SignedLiveMessage(s: sender, d: text, g: sig.base64EncodedString())
    }

    /// The message, only if `publicKey` (the server's key for this sender) really signed it for this ride session.
    static func open<T: Decodable>(_ type: T.Type, _ m: SignedLiveMessage, publicKey: String,
                                   event: String, rideId: UUID, epoch: Int) -> T? {
        guard m.d.utf8.count <= 8_192, let raw = Data(base64Encoded: publicKey), let sig = Data(base64Encoded: m.g),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              key.isValidSignature(sig, for: bytes(m.d, event: event, rideId: rideId, epoch: epoch)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(m.d.utf8))
    }

    private static func bytes(_ text: String, event: String, rideId: UUID, epoch: Int) -> Data {
        Data("convoy-live-1|\(event)|\(rideId.uuidString.lowercased())|\(epoch)|\(text)".utf8)
    }
}
