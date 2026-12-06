import AppKit
import SwiftUI
import ServiceManagement
import PostureCore

/// The menu bar item, the windows and posture:// commands. Ticks the checks once a second.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let firstLaunch: Bool
    private let checker = Checker(preferences: .load())
    private lazy var calibration = CalibrationWindow(checker: checker)
    private lazy var live = LiveWindow(checker: checker) { [weak self] in
        self?.menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    private let menu = NSMenu()
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var settingsWindow: NSWindow?
    private var shownSymbol = ""

    init(firstLaunch: Bool) {
        self.firstLaunch = firstLaunch
        super.init()
        checker.onOpenCalibration = { [weak self] in self?.calibration.show() }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        menu.delegate = self
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)       // keep ticking while the menu is open
        timer = t
        tick()
        checker.start(firstLaunch: firstLaunch)
    }

    func applicationWillTerminate(_ notification: Notification) {
        checker.stopWorkLog()
    }

    private func tick() {
        checker.tick(now: Date())
        guard let button = statusItem?.button else { return }
        // A figure while checking, a pause sign while not, a warning when something needs setting up.
        let symbol: String
        switch checker.state {
        case .starting, .watching: symbol = "figure.stand"
        case .held: symbol = "pause.circle"
        case .needsAccess, .denied, .unavailable, .notCalibrated: symbol = "exclamationmark.triangle"
        }
        if symbol != shownSymbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Posture")
            shownSymbol = symbol
        }
        button.toolTip = checker.statusLine
    }

    // MARK: Menu

    /// A click opens the window; a right-click or Control-click shows the menu.
    @objc private func clicked() {
        let e = NSApp.currentEvent
        guard e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true else { return showLive() }
        statusItem.menu = menu      // for this click only
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) { statusItem.menu = nil }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: checker.statusLine, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        add("Show Posture…", #selector(showLive), to: menu)
        add("Calibrate Posture…", #selector(openCalibration), to: menu)
        add(checker.isPaused ? "Resume" : "Pause", #selector(togglePause), to: menu)
        menu.addItem(.separator())
        add("Settings…", #selector(openSettings), key: ",", to: menu)
        add("Open at Login", #selector(toggleOpenAtLogin), to: menu).state = SMAppService.mainApp.status == .enabled ? .on : .off
        add("Quit Posture", #selector(NSApplication.terminate(_:)), key: "q", to: menu).target = NSApp
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, key: String = "", to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func openCalibration() { calibration.show() }

    @objc private func showLive() { live.show() }

    @objc private func togglePause() {
        if checker.isPaused { checker.resume() } else { checker.pause() }
        tick()
    }

    @objc private func toggleOpenAtLogin() { setOpenAtLogin(SMAppService.mainApp.status != .enabled) }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(preferences: .load()) { [weak self] p in
                p.save()
                self?.checker.apply(p)
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Posture Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: posture:// commands

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let url = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue.flatMap(URLComponents.init(string:)) else { return }
        func query(_ name: String) -> String? { url.queryItems?.first { $0.name == name }?.value }
        let minutes = query("minutes").flatMap(Double.init)
        switch url.host {
        case "show": showLive()
        case "calibrate": calibration.show()
        case "pause": checker.pause()
        case "resume": checker.resume()
        case "snooze": checker.pause(until: Date().addingTimeInterval((minutes ?? Checker.notNowMinutes) * 60))
        case "settings": openSettings()
        case "open-at-login": setOpenAtLogin(!["false", "0"].contains(query("enabled")))
        // Test tools, on purpose not in the menu.
        case "record": calibration.show(record: true)
        case "log": checker.startWorkLog(minutes: minutes ?? 30)
        case "log-stop": checker.stopWorkLog()
        default: break
        }
        tick()
    }
}
