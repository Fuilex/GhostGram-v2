import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class RequestVerificationTests: XCTestCase {
    func testFailedChallengeResolvesWithoutWaitingForTimer() {
        for source in [Signal<String?, NoError>.single(nil), .single(""), .complete()] {
            var results: [String] = []
            var completed = false
            let disposable = requestVerificationResult(source, fallback: "RECAPTCHA_TIMEOUT").start(next: {
                results.append($0)
            }, completed: {
                completed = true
            })
            XCTAssertEqual(results, ["RECAPTCHA_TIMEOUT"])
            XCTAssertTrue(completed)
            disposable.dispose()
        }
    }

    func testMissingNonceIsPendingUntilSecretArrives() {
        let secrets = Promise<[String: String]>([:])
        var results: [String] = []
        let values = secrets.get() |> map { $0["nonce"] }
        let disposable = requestVerificationResult(values, fallback: "APNS_PUSH_TIMEOUT").start(next: {
            results.append($0)
        })
        secrets.set(.single(["other": "unrelated"]))
        XCTAssertTrue(results.isEmpty)
        secrets.set(.single(["nonce": "first"]))
        secrets.set(.single(["nonce": "second"]))
        XCTAssertEqual(results, ["first"])
        disposable.dispose()
    }

    func testSuccessDoesNotAlsoEmitFallbackOnCompletion() {
        var results: [String] = []
        let disposable = requestVerificationResult(.single("token"), fallback: "RECAPTCHA_TIMEOUT").start(next: {
            results.append($0)
        })
        XCTAssertEqual(results, ["token"])
        disposable.dispose()
    }

    func testMissingCallbackStillTimesOut() {
        let completed = self.expectation(description: "verification resolved")
        var results: [String] = []
        let disposable = requestVerificationResult(.never(), fallback: "RECAPTCHA_TIMEOUT", wait: 0.01).start(next: {
            results.append($0)
        }, completed: {
            completed.fulfill()
        })
        self.wait(for: [completed], timeout: 2.0)
        XCTAssertEqual(results, ["RECAPTCHA_TIMEOUT"])
        disposable.dispose()
    }
}
