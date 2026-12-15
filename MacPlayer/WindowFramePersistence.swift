import SwiftUI
import AppKit

/// Saves and restores an individual window's frame using AppKit's autosave support.
/// The view waits until it is attached to a real window before configuring persistence.
struct WindowFramePersistence: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> WindowFrameTrackingView {
        WindowFrameTrackingView(name: name)
    }

    func updateNSView(_ nsView: WindowFrameTrackingView, context: Context) {
        nsView.configureIfNeeded()
    }
}

final class WindowFrameTrackingView: NSView {
    private let autosaveName: String
    private var configuredWindowNumber: Int?

    init(name: String) {
        self.autosaveName = name
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureIfNeeded()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        configureIfNeeded()
    }

    func configureIfNeeded() {
        guard let window else { return }
        guard configuredWindowNumber != window.windowNumber else { return }
        configuredWindowNumber = window.windowNumber
        window.identifier = NSUserInterfaceItemIdentifier(autosaveName)

        // AppKit automatically saves the frame after the user moves or resizes the window.
        if window.frameAutosaveName != autosaveName {
            window.setFrameAutosaveName(autosaveName)
            _ = window.setFrameUsingName(autosaveName)
        }
    }
}
