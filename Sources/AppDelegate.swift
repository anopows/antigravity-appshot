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
    private var carbonHandlerInstalled = false
    private var doubleModifierMonitor: DoubleModifierMonitor?
    private var permissionsController = PermissionsPanelController()
    private var isCapturing = false
    private var hotkeySpec: HotkeySpec = .defaultHotkey

    func applicationDidFinishLaunching(_ notification: Notification) {
        hotkeySpec = WindowCapture.configuredHotkey()
        setupMenuBar()
        registerActiveTrigger()
    }

    private func setupMenuBar() {
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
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

        // Trigger Hotkey submenu
        let hotkeyRoot = NSMenuItem(title: "Trigger Hotkey (\(hotkeySpec.displayLabel))", action: nil, keyEquivalent: "")
        let hotkeyMenu = NSMenu()
        let presets: [(title: String, preset: String, spec: HotkeySpec)] = [
            ("Double Shift (Left⇧+Right⇧) — Default", "double-shift", .doubleModifier(.shift)),
            ("Control + Option + A (⌃⌥A)", "ctrl+opt+a", .fallbackKeyCombo),
            ("Double Command (Left⌘+Right⌘)", "double-command", .doubleModifier(.command)),
            ("Double Option (Left⌥+Right⌥)", "double-option", .doubleModifier(.option)),
            ("Control + Option + S (⌃⌥S)", "ctrl+opt+s", HotkeySpec.parse(preset: "ctrl+opt+s", key: nil, modifiers: nil)),
        ]
        for entry in presets {
            let item = NSMenuItem(title: entry.title, action: #selector(selectHotkeyPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.preset
            item.state = (hotkeySpec == entry.spec) ? .on : .off
            hotkeyMenu.addItem(item)
        }
        hotkeyRoot.submenu = hotkeyMenu
        menu.addItem(hotkeyRoot)

        // Shutter Flash toggle
        let flashItem = NSMenuItem(
            title: "Shutter Border Flash",
            action: #selector(toggleShutterFlash),
            keyEquivalent: ""
        )
        flashItem.target = self
        flashItem.state = WindowCapture.configuredShutterFlash() ? .on : .off
        menu.addItem(flashItem)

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

    private func unregisterActiveTrigger() {
        doubleModifierMonitor?.stop()
        doubleModifierMonitor = nil
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    private func registerActiveTrigger() {
        unregisterActiveTrigger()

        let triggerAction: () -> Void = { [weak self] in
            let autoBeam = WindowCapture.configuredAutoBeam()
            self?.triggerCapture(beam: autoBeam)
        }

        switch hotkeySpec.mode {
        case .doubleModifier(let kind):
            let monitor = DoubleModifierMonitor(kind: kind, onTrigger: triggerAction)
            monitor.start()
            self.doubleModifierMonitor = monitor

        case .keyCombo(let keyCode, let modifiers):
            HotkeyBridge.onTrigger = triggerAction
            if !carbonHandlerInstalled {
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
                carbonHandlerInstalled = true
            }

            let hotKeyID = EventHotKeyID(signature: OSType(0x41475953), id: 1) // 'AGYS'
            let status = RegisterEventHotKey(
                keyCode,
                modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )
            if status != noErr {
                fputs("[antigravity-appshot] Failed to register hotkey \(hotkeySpec.displayLabel) (OSStatus \(status))\n", stderr)
            }
        }
    }

    @objc private func selectHotkeyPreset(_ sender: NSMenuItem) {
        guard let preset = sender.representedObject as? String else { return }
        WindowCapture.saveHotkeyPreset(preset)
        hotkeySpec = WindowCapture.configuredHotkey()
        registerActiveTrigger()
        setupMenuBar()
    }

    @objc private func toggleShutterFlash() {
        let next = !WindowCapture.configuredShutterFlash()
        UserDefaults.standard.set(next, forKey: "ShutterFlash")
        setupMenuBar()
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
        permissionsController.show()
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
        unregisterActiveTrigger()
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
            includeShadow: WindowCapture.configuredIncludeShadow(),
            showShutterFlash: WindowCapture.configuredShutterFlash(),
            maxImageDimension: WindowCapture.configuredMaxImageDimension(),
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
