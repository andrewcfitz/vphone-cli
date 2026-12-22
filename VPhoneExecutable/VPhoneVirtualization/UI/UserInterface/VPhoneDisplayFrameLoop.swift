import AppKit
import Foundation

/// Asks the guest for one frame of a render display at a time.
@MainActor
final class VPhoneDisplayFrameLoop {
    private var task: Task<Void, Never>?

    /// `show` gets each frame, or the error that kept it from arriving.
    func start(method: String, control: VPhoneGuestControl, show: @escaping @MainActor (Result<NSImage, Error>) -> Void) {
        stop()
        task = Task { [weak control] in
            while !Task.isCancelled {
                guard let control else { return }
                let started = ContinuousClock.now
                do {
                    let frame = try await control.call(method)
                    if Task.isCancelled { return }
                    guard let encoded = frame["data"] as? String,
                          let data = Data(base64Encoded: encoded), let image = NSImage(data: data)
                    else {
                        throw NSError(domain: "VPhoneDisplayFrameLoop", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "Invalid display frame"])
                    }
                    show(.success(image))
                } catch {
                    if Task.isCancelled { return }
                    show(.failure(error))
                    try? await Task.sleep(for: .milliseconds(500))
                }
                // Match the 60 Hz monitor without queuing frames. Slow capture
                // naturally reduces the rate instead of accumulating latency.
                let remaining = Duration.nanoseconds(16_666_667) - (ContinuousClock.now - started)
                if remaining > .zero { try? await Task.sleep(for: remaining) }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
