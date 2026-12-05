import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import QuartzCore

/// Global + local flagsChanged monitor implementing simultaneous dual-modifier chords
/// (e.g. Left Shift + Right Shift) with zero Input Monitoring permission required.
@MainActor
public final class DoubleModifierMonitor {
    private var tracker: DoubleModifierChordTracker
    private let onTrigger: () -> Void
    private var globalMonitor: Any?
    private var localMonitor: Any?

    public init(kind: DoubleModifierKind, onTrigger: @escaping () -> Void) {
        self.tracker = DoubleModifierChordTracker(kind: kind)
        self.onTrigger = onTrigger
    }

    public func start() {
        stop()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let rawFlags = event.modifierFlags.rawValue
            let ts = event.timestamp
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.processFlags(rawFlags: rawFlags, timestamp: ts)
                }
            } else {
                Task { @MainActor in
                    self?.processFlags(rawFlags: rawFlags, timestamp: ts)
                }
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let rawFlags = event.modifierFlags.rawValue
            let ts = event.timestamp
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.processFlags(rawFlags: rawFlags, timestamp: ts)
                }
            } else {
                Task { @MainActor in
                    self?.processFlags(rawFlags: rawFlags, timestamp: ts)
                }
            }
            return event
        }
    }

    public func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        tracker.reset()
    }

    private func processFlags(rawFlags: UInt, timestamp: Double) {
        let triggered = tracker.handleFlagsChanged(
            rawModifierFlags: rawFlags,
            timestamp: timestamp
        ) { after, before in
            // Public CoreGraphics API — no Input Monitoring permission needed.
            // Detects if any regular key was pressed between modifier 1 and modifier 2
            // (prevents false triggers when fast-typing uppercase words like "HTTP").
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            let lastKeyDown = now - elapsed
            return lastKeyDown > after
        }
        if triggered {
            onTrigger()
        }
    }

    deinit {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
    }
}

/// Renders a brief, subtle, click-through shutter border flash directly over the captured window.
public enum ShutterOverlay {
    public static func flash(cgWindowBounds: CGRect) {
        guard cgWindowBounds.width >= 40, cgWindowBounds.height >= 40 else { return }
        DispatchQueue.main.async {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            guard primaryHeight > 0 else { return }
            let cocoaRect = NSRect(
                x: cgWindowBounds.origin.x,
                y: primaryHeight - cgWindowBounds.origin.y - cgWindowBounds.size.height,
                width: cgWindowBounds.size.width,
                height: cgWindowBounds.size.height
            )

            let panel = NSPanel(
                contentRect: cocoaRect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.isReleasedWhenClosed = false

            let view = NSView(frame: NSRect(origin: .zero, size: cocoaRect.size))
            view.wantsLayer = true
            if let layer = view.layer {
                layer.cornerRadius = 11.0
                layer.masksToBounds = true
                layer.borderWidth = 3.0
                layer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
                layer.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            }
            panel.contentView = view
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0.0
            }, completionHandler: {
                panel.orderOut(nil)
                panel.close()
            })
        }
    }
}

/// Floating, live-polling Permissions Setup panel so users see checkmarks turn green
/// immediately as they toggle Screen Recording and Accessibility in System Settings.
@MainActor
public final class PermissionsPanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var pollTimer: Timer?
    private var screenStatusLabel: NSTextField?
    private var axStatusLabel: NSTextField?
    private var summaryLabel: NSTextField?

    public func show() {
        if let existing = panel {
            refreshStatus()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            startPolling()
            return
        }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 265),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Antigravity Appshot Permissions"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()

        let root = NSView(frame: panel.contentView!.bounds)
        root.autoresizingMask = [.width, .height]

        let header = NSTextField(labelWithString: "Grant two macOS permissions to enable instant window capture:")
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.frame = NSRect(x: 20, y: 222, width: 390, height: 22)
        root.addSubview(header)

        let screenLabel = NSTextField(labelWithString: "")
        screenLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        screenLabel.frame = NSRect(x: 20, y: 178, width: 250, height: 22)
        root.addSubview(screenLabel)
        self.screenStatusLabel = screenLabel

        let screenBtn = NSButton(title: "Open Screen Recording", target: self, action: #selector(openScreenSettings))
        screenBtn.bezelStyle = .rounded
        screenBtn.frame = NSRect(x: 256, y: 173, width: 154, height: 30)
        root.addSubview(screenBtn)

        let screenHint = NSTextField(labelWithString: "Captures crisp window screenshots without wallpaper fallback.")
        screenHint.font = .systemFont(ofSize: 11)
        screenHint.textColor = .secondaryLabelColor
        screenHint.frame = NSRect(x: 20, y: 156, width: 390, height: 16)
        root.addSubview(screenHint)

        let axLabel = NSTextField(labelWithString: "")
        axLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        axLabel.frame = NSRect(x: 20, y: 116, width: 250, height: 22)
        root.addSubview(axLabel)
        self.axStatusLabel = axLabel

        let axBtn = NSButton(title: "Open Accessibility", target: self, action: #selector(openAXSettings))
        axBtn.bezelStyle = .rounded
        axBtn.frame = NSRect(x: 256, y: 111, width: 154, height: 30)
        root.addSubview(axBtn)

        let axHint = NSTextField(labelWithString: "Reads window UI tree, selected text, and beams captures (⌘L → ⌘V).")
        axHint.font = .systemFont(ofSize: 11)
        axHint.textColor = .secondaryLabelColor
        axHint.frame = NSRect(x: 20, y: 94, width: 390, height: 16)
        root.addSubview(axHint)

        let summary = NSTextField(labelWithString: "")
        summary.font = .systemFont(ofSize: 11.5)
        summary.textColor = .secondaryLabelColor
        summary.frame = NSRect(x: 20, y: 58, width: 390, height: 24)
        root.addSubview(summary)
        self.summaryLabel = summary

        let revealBtn = NSButton(title: "Reveal App in Finder", target: self, action: #selector(revealAppInFinder))
        revealBtn.bezelStyle = .rounded
        revealBtn.frame = NSRect(x: 20, y: 16, width: 155, height: 30)
        root.addSubview(revealBtn)

        let doneBtn = NSButton(title: "Done", target: self, action: #selector(closePanel))
        doneBtn.bezelStyle = .rounded
        doneBtn.keyEquivalent = "\r"
        doneBtn.frame = NSRect(x: 330, y: 16, width: 80, height: 30)
        root.addSubview(doneBtn)

        panel.contentView = root
        self.panel = panel

        refreshStatus()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        startPolling()
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStatus()
            }
        }
    }

    private func refreshStatus() {
        let scr = CGPreflightScreenCaptureAccess()
        let ax = AXIsProcessTrusted()

        screenStatusLabel?.stringValue = scr ? "Screen Recording: Granted ✓" : "Screen Recording: Missing"
        screenStatusLabel?.textColor = scr ? .systemGreen : .labelColor

        axStatusLabel?.stringValue = ax ? "Accessibility: Granted ✓" : "Accessibility: Missing"
        axStatusLabel?.textColor = ax ? .systemGreen : .labelColor

        if scr && ax {
            summaryLabel?.stringValue = "All permissions granted — ready to capture with \(WindowCapture.configuredHotkey().displayLabel)."
            summaryLabel?.textColor = .systemGreen
        } else {
            summaryLabel?.stringValue = "Enable \"Antigravity Appshot\" in System Settings (updates live)."
            summaryLabel?.textColor = .secondaryLabelColor
        }
    }

    @objc private func openScreenSettings() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openAXSettings() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func revealAppInFinder() {
        let bundleURL = Bundle.main.bundleURL
        NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
    }

    @objc private func closePanel() {
        panel?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
