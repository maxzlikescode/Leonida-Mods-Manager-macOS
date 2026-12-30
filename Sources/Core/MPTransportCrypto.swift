import CryptoKit
import Foundation

/// End-to-end encrypted transport session for 2-player multiplayer:
/// - Ephemeral Curve25519 (X25519) key agreement per connection (forward secrecy)
/// - HKDF-SHA256 directional keys (host→guest and guest→host)
/// - AES-256-GCM authenticated encryption with strict monotonic 64-bit sequence nonces (replay protection)
final class MPTransportCrypto {
    enum CryptoError: Error {
        case invalidPublicKey
        case invalidEnvelope
        case replayOrOutOfOrder
        case decryptionFailed
    }

    struct Envelope: Codable {
        var seq: UInt64
        var box: String // base64(nonce[12] || ciphertext || tag[16])
    }

    private let privateKey = Curve25519.KeyAgreement.PrivateKey()
    private var sendKey: SymmetricKey?
    private var recvKey: SymmetricKey?
    private var sendSeq: UInt64 = 0
    private var highestRecvSeq: UInt64 = 0
    private var hasReceivedFirst = false

    var isReady: Bool { sendKey != nil && recvKey != nil }

    var publicKeyBase64: String {
        privateKey.publicKey.rawRepresentation.base64EncodedString()
    }

    /// Completes X25519 key agreement and derives distinct send/receive AES-256-GCM keys.
    func establish(peerPublicKeyBase64: String, isHost: Bool, roomSalt: String) throws {
        guard let peerRaw = Data(base64Encoded: peerPublicKeyBase64),
              let peerPub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerRaw) else {
            throw CryptoError.invalidPublicKey
        }
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: peerPub)
        let salt = Data(("lml-e2e-v1|" + roomSalt.uppercased()).utf8)
        let hostToGuest = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: Data("host->guest".utf8),
            outputByteCount: 32
        )
        let guestToHost = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: Data("guest->host".utf8),
            outputByteCount: 32
        )
        if isHost {
            sendKey = hostToGuest
            recvKey = guestToHost
        } else {
            sendKey = guestToHost
            recvKey = hostToGuest
        }
        sendSeq = 0
        highestRecvSeq = 0
        hasReceivedFirst = false
    }

    func seal(_ plaintext: Data) throws -> Envelope {
        guard let key = sendKey else { throw CryptoError.invalidEnvelope }
        sendSeq &+= 1
        let seq = sendSeq
        let nonceBytes = Self.nonce(for: seq)
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let aad = Self.aad(for: seq)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
        guard let combined = sealed.combined else { throw CryptoError.invalidEnvelope }
        return Envelope(seq: seq, box: combined.base64EncodedString())
    }

    func open(_ envelope: Envelope) throws -> Data {
        guard let key = recvKey else { throw CryptoError.invalidEnvelope }
        // Strict monotonic replay protection
        if hasReceivedFirst && envelope.seq <= highestRecvSeq {
            throw CryptoError.replayOrOutOfOrder
        }
        guard let combined = Data(base64Encoded: envelope.box),
              let sealed = try? AES.GCM.SealedBox(combined: combined) else {
            throw CryptoError.invalidEnvelope
        }
        let aad = Self.aad(for: envelope.seq)
        guard let plaintext = try? AES.GCM.open(sealed, using: key, authenticating: aad) else {
            throw CryptoError.decryptionFailed
        }
        highestRecvSeq = envelope.seq
        hasReceivedFirst = true
        return plaintext
    }

    private static func nonce(for seq: UInt64) -> Data {
        var bytes = [UInt8](repeating: 0, count: 12)
        for i in 0..<8 {
            bytes[11 - i] = UInt8((seq >> (i * 8)) & 0xFF)
        }
        return Data(bytes)
    }

    private static func aad(for seq: UInt64) -> Data {
        var be = seq.bigEndian
        return Data(bytes: &be, count: 8)
    }
}
