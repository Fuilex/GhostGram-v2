import SwiftSignalKit

// Both MTProto engines need a value to resume a challenged request. An empty completion
// cancels SwiftSignalKit's timeout, so deliver the same failure as a missing callback.
func requestVerificationResult(_ values: Signal<String?, NoError>, fallback: String, wait: Double = 15.0) -> Signal<String, NoError> {
    return values
    |> map { $0 ?? "" }
    |> filter { !$0.isEmpty }
    |> then(.single(fallback))
    |> take(1)
    |> timeout(wait, queue: .mainQueue(), alternate: .single(fallback))
}
