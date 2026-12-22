import AppKit
import Foundation

/// A preview of the guest's external display, not a copy of the VM window.
/// iOS chooses the content: its native mirror or an application's external scene.
@MainActor
final class VPhoneExternalDisplayWindowController: NSWindowController, NSWindowDelegate {
    private weak var control: VPhoneGuestControl?
    private let imageView = NSImageView()
    private let frames = VPhoneDisplayFrameLoop()
    private(set) var isConfiguring = false
    var onDisconnect: (() -> Void)?

    init(control: VPhoneGuestControl) {
        self.control = control
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentAspectRatio = NSSize(width: 16, height: 9)
        window.backgroundColor = .black
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.autoresizingMask = [.width, .height]
        imageView.frame = window.contentView?.bounds ?? .zero
        window.contentView?.addSubview(imageView)
        super.init(window: window)
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func connect(width: Int, height: Int) async throws {
        guard !isConfiguring, let control else { return }
        isConfiguring = true
        defer { isConfiguring = false }
        _ = try await control.call("display.external.configure", params: ["enabled": true, "width": width, "height": height])
        let title = "External Display — \(width) × \(height)"
        window?.title = title
        imageView.image = nil
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        frames.start(method: "display.external.frame", control: control) { [weak self] frame in
            guard let self else { return }
            switch frame {
            case let .success(image):
                imageView.image = image
                window?.title = title
            case let .failure(error):
                window?.title = "\(title) — \(error.localizedDescription)"
            }
        }
    }

    func disconnect() {
        frames.stop()
        imageView.image = nil
        let control = control
        Task {
            _ = try? await control?.call("display.external.configure", params: ["enabled": false])
        }
        onDisconnect?()
    }

    func windowWillClose(_: Notification) { disconnect() }
}
