import AppKit
import SwiftUI
import Combine

/// Owns the NSStatusItem and the popover hosting the SwiftUI UI. Renders an icon tinted
/// by the current alert state and overlays a calibration badge during cold-start.
final class MenuBarController: NSObject {

    private let stateMachine: AlertStateMachine
    private let rateEngine: RateEngine
    private let settings: AppSettings
    private let store: BucketStorage
    private let clock: Clock
    private let onShowSettings: () -> Void
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()
    private var transientMonitor: Any?

    init(stateMachine: AlertStateMachine,
         rateEngine: RateEngine,
         settings: AppSettings,
         store: BucketStorage,
         clock: Clock,
         onShowSettings: @escaping () -> Void,
         onQuit: @escaping () -> Void) {
        self.stateMachine = stateMachine
        self.rateEngine = rateEngine
        self.settings = settings
        self.store = store
        self.clock = clock
        self.onShowSettings = onShowSettings
        self.onQuit = onQuit
        super.init()
        setup()
    }

    private func setup() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        refreshIcon(state: stateMachine.state, isCalibrating: rateEngine.metrics.isCalibrating)

        let popoverView = PopoverView(
            rateEngine: rateEngine,
            stateMachine: stateMachine,
            settings: settings,
            store: store,
            clock: clock,
            onShowSettings: { [weak self] in
                self?.popover.performClose(nil)
                self?.onShowSettings()
            },
            onQuit: { [weak self] in
                self?.onQuit()
            }
        )
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 320, height: 360)
        popover.contentViewController = NSHostingController(rootView: popoverView)

        stateMachine.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self = self else { return }
                self.refreshIcon(state: state, isCalibrating: self.rateEngine.metrics.isCalibrating)
            }
            .store(in: &cancellables)

        rateEngine.$metrics
            .receive(on: DispatchQueue.main)
            .map(\.isCalibrating)
            .removeDuplicates()
            .sink { [weak self] isCalibrating in
                guard let self = self else { return }
                self.refreshIcon(state: self.stateMachine.state, isCalibrating: isCalibrating)
            }
            .store(in: &cancellables)
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func refreshIcon(state: AlertState, isCalibrating: Bool) {
        guard let button = statusItem.button else { return }

        let symbolName: String
        let tint: NSColor

        switch state {
        case .overThreshold:
            symbolName = "keyboard.fill"
            tint = .systemRed
        case .approaching:
            symbolName = "keyboard.fill"
            tint = .systemOrange
        case .snoozed:
            symbolName = "keyboard"
            tint = .secondaryLabelColor
        case .calibrating, .normal:
            symbolName = "keyboard"
            tint = .labelColor
        }

        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "KeyPulse")?
            .withSymbolConfiguration(config)
        let tinted = image?.tinted(with: tint)
        if isCalibrating {
            button.image = tinted?.withCalibrationBadge()
        } else {
            button.image = tinted
        }
    }
}

private extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        color.set()
        let rect = NSRect(origin: .zero, size: size)
        rect.fill(using: .sourceAtop)
        self.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1.0)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    func withCalibrationBadge() -> NSImage {
        let badgeSize: CGFloat = 5
        let totalSize = NSSize(width: size.width + 2, height: size.height + 2)
        let image = NSImage(size: totalSize)
        image.lockFocus()
        self.draw(in: NSRect(origin: .zero, size: size))
        NSColor.systemOrange.setFill()
        let badgeRect = NSRect(
            x: totalSize.width - badgeSize,
            y: totalSize.height - badgeSize,
            width: badgeSize,
            height: badgeSize
        )
        NSBezierPath(ovalIn: badgeRect).fill()
        image.unlockFocus()
        return image
    }
}
