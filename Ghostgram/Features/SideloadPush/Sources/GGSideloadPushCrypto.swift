import Foundation
import CryptoKit

/// Pure-Foundation / CryptoKit helpers for Web Push (RFC 8291) key material and silent PCM buffers.
public enum GGSideloadPushCrypto {
    public struct WebPushKeyMaterial: Equatable {
        /// Base64URL-encoded 32-byte raw P-256 private scalar.
        public let privateKeyBase64Url: String
        /// Base64URL-encoded 65-byte uncompressed X9.63 public point (`p256dh`).
        public let publicKeyBase64Url: String
        /// Base64URL-encoded 16-byte authentication secret (`auth`).
        public let authSecretBase64Url: String
    }

    public static func base64UrlEncode(_ data: Data) -> String {
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func base64UrlDecode(_ string: String) -> Data? {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: base64)
    }

    public static func generateWebPushKeyMaterial() -> WebPushKeyMaterial {
        let privateKey = P256.KeyAgreement.PrivateKey()
        let rawPrivate = privateKey.rawRepresentation
        let uncompressedPublic = privateKey.publicKey.x963Representation
        var authBytes = [UInt8](repeating: 0, count: 16)
        for index in 0 ..< authBytes.count {
            authBytes[index] = UInt8.random(in: 0 ... 255)
        }
        return WebPushKeyMaterial(
            privateKeyBase64Url: base64UrlEncode(rawPrivate),
            publicKeyBase64Url: base64UrlEncode(uncompressedPublic),
            authSecretBase64Url: base64UrlEncode(Data(authBytes))
        )
    }

    /// Normalizes a user-entered relay base URL (strips trailing slashes, ensures https/http scheme).
    public static func normalizedRelayBaseUrl(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return nil
        }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else {
            return nil
        }
        return trimmed
    }

    /// Builds the exact JSON payload required by Telegram `account.registerDevice` with `token_type = 10`.
    public static func makeTelegramWebPushSubscriptionJson(endpoint: String, p256dh: String, auth: String) -> String? {
        let payload: [String: Any] = [
            "endpoint": endpoint,
            "keys": [
                "p256dh": p256dh,
                "auth": auth
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Generates an in-memory 1-second 8 kHz 16-bit mono silent PCM WAV buffer
    /// used by the background audio keep-alive loop (zero bundled asset files required).
    public static func makeSilentWavData(durationSeconds: Int = 1, sampleRate: UInt32 = 8000) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * (bitsPerSample / 8)
        let dataSize: UInt32 = byteRate * UInt32(max(1, durationSeconds))
        let riffChunkSize: UInt32 = 36 + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        func appendASCII(_ value: String) {
            data.append(contentsOf: value.utf8)
        }
        func appendLE(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(riffChunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }

    /// Generates an ultra-compact 8-bit unsigned mono 8 kHz silent PCM WAV (0x80 = digital silence).
    /// A 60-second buffer takes only ~480 KB and loops once per minute instead of 30×/min.
    public static func makeLowPowerSilentWavData(durationSeconds: Int = 60, sampleRate: UInt32 = 8000) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 8
        let byteRate: UInt32 = sampleRate * UInt32(channels)
        let blockAlign: UInt16 = channels
        let dataSize: UInt32 = byteRate * UInt32(max(1, durationSeconds))
        let riffChunkSize: UInt32 = 36 + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        func appendASCII(_ value: String) {
            data.append(contentsOf: value.utf8)
        }
        func appendLE(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(riffChunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)
        data.append(Data(repeating: 0x80, count: Int(dataSize)))
        return data
    }
}
