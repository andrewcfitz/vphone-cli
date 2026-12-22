import AppKit
import Foundation

/// The guest's CarPlay screen. The mouse is a finger on it.
@MainActor
final class VPhoneCarPlayWindowController: NSWindowController, NSWindowDelegate {
    private weak var control: VPhoneGuestControl?
    private let screen = VPhoneCarPlayScreenView()
    private let frames = VPhoneDisplayFrameLoop()
    private var ending: Task<Void, Never>?
    private var owesEnd = false
    private var touches: [VPhoneCarPlayScreenView.Touch] = []
    private var sending: Task<Void, Never>?
    private(set) var isConfiguring = false
    var isOpen: Bool { window?.isVisible == true || window?.isMiniaturized == true }
    var onVisibilityChange: ((Bool) -> Void)?

    init(control: VPhoneGuestControl) {
        self.control = control
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentAspectRatio = NSSize(width: 16, height: 9)
        window.backgroundColor = .black
        window.title = "CarPlay"
        window.contentView = screen
        super.init(window: window)
        window.delegate = self
        window.center()
        screen.onTouch = { [weak self] in self?.send($0) }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func connect() async throws {
        guard !isConfiguring, let control else { return }
        isConfiguring = true
        defer { isConfiguring = false }
        owesEnd = false
        await ending?.value
        do {
            _ = try await control.call("display.carplay.configure", params: ["enabled": true])
        } catch {
            // vphoned takes back a request it reports as failed. Any other
            // error leaves open whether it got one.
            if !(error is VPhoneGuestControl.GuestRPCFailure) { endCarPlay() }
            throw error
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        onVisibilityChange?(true)
        frames.start(method: "display.carplay.frame", control: control) { [weak self] frame in
            guard let self else { return }
            switch frame {
            case let .success(image):
                screen.image = image
                window?.subtitle = ""
            case let .failure(error):
                window?.subtitle = error.localizedDescription
            }
        }
    }

    func windowWillClose(_: Notification) {
        frames.stop()
        touches = []
        screen.image = nil
        endCarPlay()
        onVisibilityChange?(false)
    }

    /// Asks until the guest answers. A paused or disconnected guest refuses,
    /// and would come back with CarPlay on and no window to close.
    private func endCarPlay() {
        owesEnd = true
        let touch = sending
        ending = Task { [weak self] in
            await touch?.value
            while let self, owesEnd, let control {
                do {
                    _ = try await control.call("display.carplay.configure", params: ["enabled": false])
                    owesEnd = false
                } catch is VPhoneGuestControl.GuestRPCFailure {
                    owesEnd = false
                } catch {
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }

    // MARK: - Touch

    /// One call at a time keeps a finger's events in order. A move that has
    /// not left yet is replaced by the next one.
    private func send(_ touch: VPhoneCarPlayScreenView.Touch) {
        if touch.phase == "move", touches.last?.phase == "move" { touches.removeLast() }
        touches.append(touch)
        guard sending == nil else { return }
        sending = Task { [weak self] in
            while let self, let control, !touches.isEmpty {
                let next = touches.removeFirst()
                _ = try? await control.call("display.carplay.touch", params: ["phase": next.phase, "x": next.x, "y": next.y])
            }
            self?.sending = nil
        }
    }
}

// MARK: - VPhoneCarPlayScreenView

final class VPhoneCarPlayScreenView: NSImageView {
    struct Touch {
        let phase: String
        let x: Double
        let y: Double
    }

    var onTouch: ((Touch) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageScaling = .scaleProportionallyUpOrDown
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { touch("down", event) }
    override func mouseDragged(with event: NSEvent) { touch("move", event) }
    override func mouseUp(with event: NSEvent) { touch("up", event) }

    private func touch(_ phase: String, _ event: NSEvent) {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return }
        // In full screen the picture does not fill the view.
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let point = convert(event.locationInWindow, from: nil)
        let x = 0.5 + (point.x - bounds.midX) / (size.width * scale)
        let up = 0.5 + (point.y - bounds.midY) / (size.height * scale)
        onTouch?(Touch(phase: phase, x: min(max(x, 0), 1), y: min(max(isFlipped ? up : 1 - up, 0), 1)))
    }
}
