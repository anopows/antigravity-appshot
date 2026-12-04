import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

@MainActor
final class HotkeyBridge {
    static var onTrigger: (() -> Void)?
}

private let hotKeyHandler: EventHandlerUPP = { _, _, _ in
    Task { @MainActor in
        HotkeyBridge.onTrigger?()
    }
    return noErr
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var hotKeyRef: EventHotKeyRef?
    private var isCapturing = false
    private var hotkeySpec: HotkeySpec = .defaultHotkey

    func applicationDidFinishLaunching(_ notification: Notification) {
        hotkeySpec = WindowCapture.configuredHotkey()
        setupMenuBar()
        registerGlobalHotKey()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            if let img = NSImage(
                systemSymbolName: "camera.viewfinder",
                accessibilityDescription: "Antigravity Appshot"
            ) {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "AS"
            }
            btn.toolTip = "Antigravity Appshot (\(hotkeySpec.displayLabel))"
        }

        let menu = NSMenu()

        let beamTitle = WindowCapture.configuredAutoBeam()
            ? "Capture & Beam to Antigravity (\(hotkeySpec.displayLabel))"
            : "Capture & Beam to Antigravity"
        let beamItem = NSMenuItem(
            title: beamTitle,
            action: #selector(triggerBeamFromMenu),
            keyEquivalent: ""
        )
        beamItem.target = self
        menu.addItem(beamItem)

        let captureOnlyItem = NSMenuItem(
            title: "Capture Only (Save & Copy)",
            action: #selector(triggerCaptureOnlyFromMenu),
            keyEquivalent: ""
        )
        captureOnlyItem.target = self
        menu.addItem(captureOnlyItem)

        menu.addItem(NSMenuItem.separator())

        let permItem = NSMenuItem(
            title: "Permissions Status & Setup…",
            action: #selector(showPermissionsSetup),
            keyEquivalent: ""
        )
        permItem.target = self
        menu.addItem(permItem)

        let doctorItem = NSMenuItem(
            title: "Run Self-Check…",
            action: #selector(runSelfCheckDialog),
            keyEquivalent: ""
        )
        doctorItem.target = self
        menu.addItem(doctorItem)

        let openDir = NSMenuItem(
            title: "Open Appshots Folder",
            action: #selector(openAppshotsDir),
            keyEquivalent: ""
        )
        openDir.target = self
        menu.addItem(openDir)

        menu.addItem(NSMenuItem.separator())

        let versionItem = NSMenuItem(
            title: "Antigravity Appshot v\(AppshotConstants.appVersion)",
            action: nil,
            keyEquivalent: ""
        )
        versionItem.isEnabled = false
        menu.addItem(versionItem)

        let quitItem = NSMenuItem(
            title: "Quit Antigravity Appshot",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    private func registerGlobalHotKey() {
        HotkeyBridge.onTrigger = { [weak self] in
            let autoBeam = WindowCapture.configuredAutoBeam()
            self?.triggerCapture(beam: autoBeam)
        }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyHandler,
            1,
            &eventType,
            nil,
            nil
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x41475953), id: 1) // 'AGYS'
        let status = RegisterEventHotKey(
            hotkeySpec.keyCode,
            hotkeySpec.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            fputs("[antigravity-appshot] Failed to register hotkey \(hotkeySpec.displayLabel) (OSStatus \(status))\n", stderr)
        }
    }

    @objc private func triggerBeamFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.triggerCapture(beam: true)
        }
    }

    @objc private func triggerCaptureOnlyFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.triggerCapture(beam: false)
        }
    }

    @objc private func showPermissionsSetup() {
        let ax = AXIsProcessTrusted()
        let scr = CGPreflightScreenCaptureAccess()

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Antigravity Appshot Permissions"
        alert.informativeText = """
        Screen Recording: \(scr ? "Granted ✓" : "Missing — required for window screenshots")
        Accessibility: \(ax ? "Granted ✓" : "Missing — required for window text & auto-paste")

        Enable "Antigravity Appshot" in System Settings → Privacy & Security.
        (Some macOS versions label Accessibility as "Device Control and Data Access".)
        """
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Open Screen Recording Settings")

        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        } else if response == .alertThirdButtonReturn {
            _ = CGRequestScreenCaptureAccess()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func runSelfCheckDialog() {
        let report = WindowCapture.buildDoctorReport()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = report.ready
            ? "Antigravity Appshot Is Ready"
            : "Antigravity Appshot Needs Setup"
        alert.informativeText = """
        Hotkey: \(report.hotkey)
        Screen Recording: \(report.screen_recording_granted ? "Granted ✓" : "Missing ✗")
        Accessibility: \(report.accessibility_granted ? "Granted ✓" : "Missing ✗")
        Antigravity App: \(report.antigravity_installed ? "Found ✓" : "Not found ✗")
        Antigravity Plugin: \(report.plugin_installed ? "Installed ✓" : "Missing ✗")
        Captures Folder: \(report.storage_dir_writable ? "Writable ✓" : "Not writable ✗")

        Press \(report.hotkey) from any window to capture and beam it into Antigravity.
        """
        alert.addButton(withTitle: "OK")
        if !report.accessibility_granted || !report.screen_recording_granted {
            alert.addButton(withTitle: "Open Permissions…")
        }
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            showPermissionsSetup()
        }
    }

    @objc private func openAppshotsDir() {
        let dir = AppshotCore.defaultStorageDir()
        try? AppshotCore.ensurePrivateDirectory(dir, tightenExistingPermissions: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func triggerCapture(beam: Bool) {
        guard !isCapturing else { return }
        isCapturing = true

        // Snapshot frontmost app IMMEDIATELY on main thread before switching focus
        let snapshot = WindowCapture.snapshotFrontmostApp()
        let options = CaptureOptions(
            beam: beam,
            openAntigravity: beam,
            copyToClipboard: true,
            outputDir: nil,
            maxHistory: WindowCapture.configuredMaxHistory(),
            jsonOutput: false
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                DispatchQueue.main.async { self?.isCapturing = false }
            }
            _ = WindowCapture.performCapture(snapshot: snapshot, options: options)
        }
    }
}
