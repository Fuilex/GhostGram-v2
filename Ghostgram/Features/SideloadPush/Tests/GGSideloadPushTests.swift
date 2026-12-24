import XCTest

final class GGSideloadPushTests: XCTestCase {
    func testWebPushKeyMaterialLengthAndEncoding() {
        let keys = GGSideloadPushCrypto.generateWebPushKeyMaterial()
        let priv = GGSideloadPushCrypto.base64UrlDecode(keys.privateKeyBase64Url)
        let pub = GGSideloadPushCrypto.base64UrlDecode(keys.publicKeyBase64Url)
        let auth = GGSideloadPushCrypto.base64UrlDecode(keys.authSecretBase64Url)

        XCTAssertEqual(priv?.count, 32)
        XCTAssertEqual(pub?.count, 65)
        XCTAssertEqual(pub?.first, 0x04)
        XCTAssertEqual(auth?.count, 16)
        XCTAssertFalse(keys.publicKeyBase64Url.contains("+"))
        XCTAssertFalse(keys.publicKeyBase64Url.contains("/"))
        XCTAssertFalse(keys.publicKeyBase64Url.contains("="))
    }

    func testRelayUrlNormalization() {
        XCTAssertEqual(
            GGSideloadPushCrypto.normalizedRelayBaseUrl("  my-worker.workers.dev/// "),
            "https://my-worker.workers.dev"
        )
        XCTAssertEqual(
            GGSideloadPushCrypto.normalizedRelayBaseUrl("http://localhost:8787/"),
            "http://localhost:8787"
        )
        XCTAssertNil(GGSideloadPushCrypto.normalizedRelayBaseUrl("   "))
    }

    func testTelegramWebPushSubscriptionJson() throws {
        let json = try XCTUnwrap(GGSideloadPushCrypto.makeTelegramWebPushSubscriptionJson(
            endpoint: "https://relay.example.com/push/abc",
            p256dh: "PUBKEY",
            auth: "AUTHSECRET"
        ))
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(parsed["endpoint"] as? String, "https://relay.example.com/push/abc")
        let keys = try XCTUnwrap(parsed["keys"] as? [String: String])
        XCTAssertEqual(keys["p256dh"], "PUBKEY")
        XCTAssertEqual(keys["auth"], "AUTHSECRET")
    }

    func testSilentWavHeaderAndLength() {
        let wav = GGSideloadPushCrypto.makeSilentWavData(durationSeconds: 1, sampleRate: 8000)
        XCTAssertEqual(wav.count, 44 + 16000)
        XCTAssertEqual(String(data: wav.subdata(in: 0 ..< 4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8 ..< 12), encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: wav.subdata(in: 36 ..< 40), encoding: .ascii), "data")
    }
}
