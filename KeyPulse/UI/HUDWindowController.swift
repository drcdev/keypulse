import AppKit
import SwiftUI

/// A floating, non-activating, draggable panel that hosts the HUD SwiftUI view.
final class HUDWindowController: NSWindowController {

    private let stateMachine: AlertStateMachine
    private let rateEngine: RateEngine
    private let settings: AppSettings
    private let hostingController: NSHostingController<HUDView>
    private let hudPanel: HUDPanel

    init(stateMachine: AlertStateMachine, rateEngine: RateEngine, settings: AppSettings) {
        self.stateMachine = stateMachine
        self.rateEngine = rateEngine
        self.settings = settings

        let view = HUDView(
            stateMachine: stateMachine,
            rateEngine: rateEngine,
            onSnooze: { [weak stateMachine] in stateMachine?.snooze() }
        )
        let hosting = NSHostingController(rootView: view)
        self.hostingController = hosting

        let panel = HUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.contentView = hosting.view
        panel.settings = settings
        self.hudPanel = panel

        super.init(window: panel)

        positionInitially()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func positionInitially() {
        guard let screen = NSScreen.main else { return }
        let frame = hudPanel.frame
        let target: NSRect
        if let savedOrigin = settings.hudOrigin {
            target = NSRect(origin: savedOrigin, size: frame.size)
        } else {
            let margin: CGFloat = 20
            let originX = screen.visibleFrame.maxX - frame.width - margin
            let originY = screen.visibleFrame.minY + margin
            target = NSRect(x: originX, y: originY, width: frame.width, height: frame.height)
        }
        hudPanel.setFrame(target, display: false)
    }

    func showApproaching() {
        hudPanel.setContentSize(NSSize(width: 240, height: 48))
        hudPanel.orderFrontRegardless()
    }

    func showOverThreshold() {
        hudPanel.setContentSize(NSSize(width: 320, height: 96))
        hudPanel.orderFrontRegardless()
    }

    func hide() {
        hudPanel.orderOut(nil)
    }
}

/// A non-key, non-activating panel that persists its origin after the user drags it.
final class HUDPanel: NSPanel {
    weak var settings: AppSettings?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        settings?.hudOrigin = frame.origin
    }
}
