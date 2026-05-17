import SwiftUI
import AppKit
import Combine

@main
struct KeyPulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

/// Hosts all long-lived dependencies. AppKit lifecycle is preferred over SwiftUI's app
/// scene because the app is menu-bar-only (LSUIElement) and uses an NSPanel HUD.
final class AppDelegate: NSObject, NSApplicationDelegate, AlertSoundPlaying {

    let settings = AppSettings.shared
    private let clock: Clock = SystemClock()

    var database: DatabaseManager!
    var eventTapManager: EventTapManager!
    var rateEngine: RateEngine!
    var alertStateMachine: AlertStateMachine!
    var menuBarController: MenuBarController!
    var hudController: HUDWindowController!
    var settingsWindow: NSWindow?

    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            database = try DatabaseManager.makeOnDisk()
            try pruneOldData()
        } catch {
            NSLog("KeyPulse: database init failed: \(error)")
            return
        }

        rateEngine = RateEngine(store: database, settings: settings, clock: clock)
        rateEngine.start()

        alertStateMachine = AlertStateMachine(settings: settings, clock: clock, soundPlayer: self)

        rateEngine.$metrics
            .receive(on: DispatchQueue.main)
            .sink { [weak self] metrics in
                self?.alertStateMachine.evaluate(metrics: metrics)
            }
            .store(in: &cancellables)

        hudController = HUDWindowController(stateMachine: alertStateMachine, rateEngine: rateEngine, settings: settings)
        alertStateMachine.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.applyHUD(for: state)
            }
            .store(in: &cancellables)

        menuBarController = MenuBarController(
            stateMachine: alertStateMachine,
            rateEngine: rateEngine,
            settings: settings,
            store: database,
            clock: clock,
            onShowSettings: { [weak self] in self?.showSettings() },
            onQuit: { NSApp.terminate(nil) }
        )

        // Request accessibility permission and start the tap. If permission is missing,
        // the prompt will surface and we'll retry once granted.
        if EventTapManager.ensureAccessibilityPermission(prompt: true) {
            eventTapManager = EventTapManager(store: database, clock: clock)
            _ = eventTapManager.start()
        } else {
            schedulePermissionRetry()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTapDisabled),
            name: EventTapManager.tapDisabledNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Flush any pending counter into the current minute bucket so we don't lose
        // the partial-minute tail at shutdown.
        eventTapManager?.flush()
        eventTapManager?.stop()
        rateEngine?.stop()
    }

    // MARK: - HUD coordination

    private func applyHUD(for state: AlertState) {
        switch state {
        case .approaching:
            hudController.showApproaching()
        case .overThreshold:
            hudController.showOverThreshold()
        default:
            hudController.hide()
        }
    }

    // MARK: - Settings window

    private func showSettings() {
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = SettingsView(settings: settings)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "KeyPulse Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Permissions

    private func schedulePermissionRetry() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self = self else { return }
            if EventTapManager.ensureAccessibilityPermission(prompt: false) {
                self.eventTapManager = EventTapManager(store: self.database, clock: self.clock)
                _ = self.eventTapManager.start()
            } else {
                self.schedulePermissionRetry()
            }
        }
    }

    @objc private func handleTapDisabled() {
        // Tap callback already re-enables on a transient disable; nothing more to do here.
        // Hook left in place for future UI affordance.
    }

    // MARK: - Pruning

    private func pruneOldData() throws {
        let now = clock.now()
        let retention = TimeInterval(settings.dataRetentionDays * 24 * 60 * 60)
        let cutoff = Int64(now.addingTimeInterval(-retention).timeIntervalSince1970)
        // Off-main, non-blocking — the menu bar can appear before pruning finishes.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            do { try self?.database.pruneOldRecords(olderThan: cutoff) }
            catch { NSLog("KeyPulse: prune failed: \(error)") }
        }
    }

    // MARK: - AlertSoundPlaying

    func playApproachingSound() {
        DispatchQueue.main.async {
            NSSound(named: .init("Tink"))?.play()
        }
    }

    func playOverThresholdSound() {
        DispatchQueue.main.async {
            NSSound(named: .init("Basso"))?.play()
        }
    }
}
