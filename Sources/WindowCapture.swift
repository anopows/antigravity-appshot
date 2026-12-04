import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Foundation

public struct FrontmostSnapshot: Sendable {
    public let appName: String
    public let bundleID: String
    public let pid: Int32
}

public struct CaptureOutcome: Sendable {
    public let meta: AppshotMeta
    public let metaPath: String
    public let hasImage: Bool
}

public struct DoctorReport: Codable {
    public let version: String
    public let bundle_id: String
    public let executable_path: String
    public let macos_version: String
    public let accessibility_granted: Bool
    public let screen_recording_granted: Bool
    public let storage_dir: String
    public let storage_dir_writable: Bool
    public let antigravity_installed: Bool
    public let antigravity_path: String
    public let antigravity_running: Bool
    public let plugin_installed: Bool
    public let plugin_dir: String
    public let launch_agent_installed: Bool
    public let hotkey: String
    public let ready: Bool
}

public enum WindowCapture {
    public static func axAttr(_ elem: AXUIElement, _ attr: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    public static func axString(_ elem: AXUIElement, _ attr: String) -> String? {
        guard let str = axAttr(elem, attr) as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func collectAXText(
        root: AXUIElement,
        maxNodes: Int = AppshotConstants.defaultMaxAXNodes,
        maxChars: Int = AppshotConstants.defaultMaxAXChars
    ) -> (String, String) {
        var candidates: [String] = []
        var visited = 0
        var approxChars = 0
        var foundURL = axString(root, kAXDocumentAttribute) ?? ""

        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var idx = 0

        while idx < queue.count && visited < maxNodes && approxChars < maxChars * 2 {
            let (elem, depth) = queue[idx]
            idx += 1
            visited += 1

            let role = axString(elem, kAXRoleAttribute) ?? ""
            if foundURL.isEmpty, AppshotCore.isPageURLAXRole(role), let rawURL = axAttr(elem, "AXURL") {
                if let urlObj = rawURL as? URL {
                    foundURL = urlObj.absoluteString
                } else if let str = rawURL as? String, str.hasPrefix("http") {
                    foundURL = str
                }
            }

            if (role == "AXTextField" || role == "AXComboBox"), foundURL.isEmpty,
               let val = axString(elem, kAXValueAttribute),
               AppshotCore.looksLikeBrowserURL(val) {
                foundURL = val
            }

            for attr in [kAXSelectedTextAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                if let text = axString(elem, attr), text.count >= 2 {
                    candidates.append(text)
                    approxChars += min(text.count, AppshotConstants.defaultMaxLineChars) + 1
                }
            }

            if depth < 12, let children = axAttr(elem, kAXChildrenAttribute) as? [AXUIElement] {
                for child in children.prefix(60) {
                    if queue.count >= maxNodes * 2 { break }
                    queue.append((child, depth + 1))
                }
            }
        }

        let joined = AppshotCore.deduplicateAndClipLines(
            candidates,
            maxLineChars: AppshotConstants.defaultMaxLineChars,
            maxTotalChars: maxChars
        )
        return (joined, foundURL)
    }

    public static func findFrontWindow(pid: Int32) -> (Int, String) {
        guard pid > 0 else { return (0, "") }
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
            return (0, "")
        }
        for win in list {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? Int32, ownerPID == pid else {
                continue
            }
            let layer = (win[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }
            let bounds = win[kCGWindowBounds as String] as? [String: Any]
            let width = (bounds?["Width"] as? Double) ?? 0
            let height = (bounds?["Height"] as? Double) ?? 0
            if width < 50 || height < 50 { continue }
            let wid = (win[kCGWindowNumber as String] as? Int) ?? 0
            let title = (win[kCGWindowName as String] as? String) ?? ""
            return (wid, title)
        }
        return (0, "")
    }

    public static func runProcess(
        _ path: String,
        _ args: [String],
        timeoutSeconds: TimeInterval = 5.0
    ) -> (Int32, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }

        do {
            try proc.run()
        } catch {
            return (-1, "")
        }

        var outData = Data()
        let outLock = NSLock()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            outLock.lock()
            outData = data
            outLock.unlock()
            readGroup.leave()
        }
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            _ = errPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        if done.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            proc.terminate()
            if done.wait(timeout: .now() + 0.3) == .timedOut {
                _ = Darwin.kill(proc.processIdentifier, SIGKILL)
                _ = done.wait(timeout: .now() + 0.5)
            }
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            _ = readGroup.wait(timeout: .now() + 0.3)
            return (-2, "")
        }

        _ = readGroup.wait(timeout: .now() + 1.0)
        outLock.lock()
        let captured = outData
        outLock.unlock()
        let out = String(data: captured, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (proc.terminationStatus, out)
    }

    public static func browserURLFallback(bundleID: String) -> String {
        guard let script = AppshotCore.appleScriptForBrowserURL(bundleID: bundleID) else {
            return ""
        }
        let (code, out) = runProcess("/usr/bin/osascript", ["-e", script], timeoutSeconds: 2.0)
        return code == 0 ? out : ""
    }

    public static func postCmdKey(_ keyCode: CGKeyCode) {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    public static func findAntigravityAppURL() -> URL? {
        let defaults = UserDefaults.standard
        if let custom = defaults.string(forKey: "AntigravityAppPath"), !custom.isEmpty {
            let url = URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        let candidates = [
            URL(fileURLWithPath: "/Applications/Antigravity.app"),
            AppshotCore.currentHomeDirectory().appendingPathComponent("Applications/Antigravity.app"),
        ]
        for candidate in candidates where FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        let bundleID = antigravityBundleID()
        if let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return found
        }
        return nil
    }

    public static func antigravityBundleID() -> String {
        let custom = UserDefaults.standard.string(forKey: "AntigravityBundleID")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let custom, !custom.isEmpty {
            return custom
        }
        return AppshotConstants.defaultAntigravityBundleID
    }

    public static func configuredHotkey() -> HotkeySpec {
        let defaults = UserDefaults.standard
        return HotkeySpec.parse(
            key: defaults.string(forKey: "HotkeyKey"),
            modifiers: defaults.string(forKey: "HotkeyModifiers")
        )
    }

    public static func configuredMaxHistory() -> Int {
        let stored = UserDefaults.standard.integer(forKey: "MaxHistory")
        if stored >= 1 && stored <= 500 {
            return stored
        }
        return AppshotConstants.defaultMaxHistory
    }

    public static func configuredAutoBeam() -> Bool {
        if UserDefaults.standard.object(forKey: "AutoBeam") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "AutoBeam")
    }

    public static func configuredAllowFullscreenFallback() -> Bool {
        return UserDefaults.standard.bool(forKey: "AllowFullscreenFallback")
    }

    public static func snapshotFrontmostApp() -> FrontmostSnapshot {
        let front = NSWorkspace.shared.frontmostApplication
        return FrontmostSnapshot(
            appName: front?.localizedName ?? "Unknown",
            bundleID: front?.bundleIdentifier ?? "",
            pid: front?.processIdentifier ?? 0
        )
    }

    private static func isTargetFrontmost(_ bundleID: String) -> Bool {
        var result = false
        let check = {
            result = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
        }
        if Thread.isMainThread {
            check()
        } else {
            DispatchQueue.main.sync(execute: check)
        }
        return result
    }

    public static func performCapture(
        snapshot: FrontmostSnapshot,
        options: CaptureOptions
    ) -> CaptureOutcome? {
        let fm = FileManager.default
        let isDefaultDir = options.outputDir == nil
        let baseDir = options.outputDir ?? AppshotCore.defaultStorageDir()
        let now = Date()
        let ts = AppshotCore.formatUTCTimestamp(now)
        let epoch = Int(now.timeIntervalSince1970)
        let effectiveMaxHistory = options.maxHistory ?? configuredMaxHistory()
        let allowFullscreen = options.allowFullscreenFallback || configuredAllowFullscreenFallback()

        guard let outDir = try? AppshotCore.allocateCaptureDirectory(
            baseDir: baseDir,
            timestamp: ts,
            tightenExistingPermissions: isDefaultDir,
            fm: fm
        ) else {
            return nil
        }

        let imgURL = outDir.appendingPathComponent("window.png")

        var (windowID, windowTitle) = findFrontWindow(pid: snapshot.pid)
        let axTrusted = AXIsProcessTrusted()
        var axText = ""
        var pageURL = ""

        if axTrusted && snapshot.pid > 0 {
            let appElem = AXUIElementCreateApplication(snapshot.pid)
            let focusedWin = axAttr(appElem, kAXFocusedWindowAttribute)
                ?? axAttr(appElem, kAXMainWindowAttribute)
            if let winObj = focusedWin {
                let winElem = winObj as! AXUIElement
                if windowTitle.isEmpty, let title = axString(winElem, kAXTitleAttribute) {
                    windowTitle = title
                }
                (axText, pageURL) = collectAXText(root: winElem)
            }
        }

        if pageURL.isEmpty {
            pageURL = browserURLFallback(bundleID: snapshot.bundleID)
        }

        var capturedWindowOnly = false
        if windowID > 0 {
            let (rc, _) = runProcess(
                "/usr/sbin/screencapture",
                ["-x", "-l", String(windowID), imgURL.path],
                timeoutSeconds: 8.0
            )
            if rc == 0,
               let attrs = try? fm.attributesOfItem(atPath: imgURL.path),
               let size = attrs[.size] as? Int,
               size > 0 {
                capturedWindowOnly = true
                _ = chmod(imgURL.path, 0o600)
            }
        }
        if !capturedWindowOnly && allowFullscreen {
            let (rc, _) = runProcess("/usr/sbin/screencapture", ["-x", imgURL.path], timeoutSeconds: 8.0)
            if rc == 0 {
                _ = chmod(imgURL.path, 0o600)
            }
        }

        let hasImage = (try? fm.attributesOfItem(atPath: imgURL.path)[.size] as? Int)
            .map { $0 > 0 } ?? false

        let meta = AppshotMeta(
            app_name: snapshot.appName,
            bundle_id: snapshot.bundleID,
            pid: snapshot.pid,
            window_id: windowID,
            window_title: windowTitle,
            url: pageURL,
            ax_trusted: axTrusted,
            ax_text: axText,
            timestamp: ts,
            captured_epoch: epoch,
            image_path: hasImage ? imgURL.path : "",
            captured_window_only: capturedWindowOnly
        )

        guard let metaURL = try? AppshotCore.writeMetadata(meta, captureDir: outDir, baseDir: baseDir) else {
            return nil
        }

        let latestPNGURL = baseDir.appendingPathComponent("latest.png")
        var copiedPNG = false
        if hasImage, let pngData = try? Data(contentsOf: imgURL) {
            do {
                try pngData.write(to: latestPNGURL, options: .atomic)
                _ = chmod(latestPNGURL.path, 0o600)
            } catch {
                try? fm.removeItem(at: latestPNGURL)
            }
            if options.copyToClipboard {
                var didSet = false
                let copyBlock = {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    didSet = pb.setData(pngData, forType: .png)
                }
                if Thread.isMainThread {
                    copyBlock()
                } else {
                    DispatchQueue.main.sync(execute: copyBlock)
                }
                copiedPNG = didSet
            }
        } else {
            // Keep latest.png consistent with latest.json on metadata-only captures
            try? fm.removeItem(at: latestPNGURL)
        }

        AppshotCore.pruneOldCaptures(in: baseDir, keepNewest: effectiveMaxHistory, fm: fm)

        if options.beam || options.openAntigravity {
            let shouldPaste = options.beam && copiedPNG && axTrusted
            beamToAntigravity(pasteImage: shouldPaste)
        }

        return CaptureOutcome(meta: meta, metaPath: metaURL.path, hasImage: hasImage)
    }

    public static func beamToAntigravity(pasteImage: Bool) {
        let targetBundleID = antigravityBundleID()
        let activateBlock = {
            if let agy = NSRunningApplication.runningApplications(withBundleIdentifier: targetBundleID).first {
                agy.activate(options: [.activateAllWindows])
            } else if let appURL = findAntigravityAppURL() {
                NSWorkspace.shared.open(appURL)
            }
        }
        if Thread.isMainThread {
            activateBlock()
        } else {
            DispatchQueue.main.sync(execute: activateBlock)
        }

        guard pasteImage else { return }

        // Wait up to 2.0s until Antigravity is confirmed frontmost
        var becameFront = false
        for _ in 0..<20 {
            if isTargetFrontmost(targetBundleID) {
                becameFront = true
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard becameFront else { return }

        // Let Electron focus settle, re-verifying target focus before each key event
        Thread.sleep(forTimeInterval: 0.22)
        guard isTargetFrontmost(targetBundleID) else { return }
        postCmdKey(CGKeyCode(kVK_ANSI_L))

        Thread.sleep(forTimeInterval: 0.12)
        guard isTargetFrontmost(targetBundleID) else { return }
        postCmdKey(CGKeyCode(kVK_ANSI_V))
    }

    public static func buildDoctorReport() -> DoctorReport {
        let fm = FileManager.default
        let home = AppshotCore.currentHomeDirectory()
        let storageDir = AppshotCore.defaultStorageDir()
        var writable = false
        do {
            let exists = fm.fileExists(atPath: storageDir.path)
            if exists {
                try AppshotCore.validatePrivateDirectory(
                    storageDir,
                    createIfMissing: false,
                    tightenExistingPermissions: false,
                    fm: fm
                )
                let probe = storageDir.appendingPathComponent(".write-probe-\(ProcessInfo.processInfo.processIdentifier)")
                try Data("ok".utf8).write(to: probe, options: .atomic)
                try? fm.removeItem(at: probe)
                writable = true
            } else {
                // Report whether the parent directory allows creating private storage without mutating existing dirs
                let parent = storageDir.deletingLastPathComponent()
                writable = fm.isWritableFile(atPath: parent.path) || fm.isWritableFile(atPath: home.path)
            }
        } catch {
            writable = false
        }

        let axGranted = AXIsProcessTrusted()
        let screenGranted = CGPreflightScreenCaptureAccess()
        let agyURL = findAntigravityAppURL()
        let agyRunning = !NSRunningApplication.runningApplications(
            withBundleIdentifier: antigravityBundleID()
        ).isEmpty

        let pluginDir = home.appendingPathComponent(".gemini/config/plugins/antigravity-appshot")
        let pluginInstalled = fm.fileExists(atPath: pluginDir.appendingPathComponent("plugin.json").path)
            && fm.fileExists(atPath: pluginDir.appendingPathComponent("mcp_config.json").path)
            && fm.fileExists(atPath: pluginDir.appendingPathComponent("scripts/appshot_mcp.py").path)

        let launchAgentPlist = home.appendingPathComponent(
            "Library/LaunchAgents/\(AppshotConstants.bundleIdentifier).plist"
        )
        let launchAgentInstalled = fm.fileExists(atPath: launchAgentPlist.path)
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let bundleID = Bundle.main.bundleIdentifier ?? "(unbundled)"
        let execPath = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ""
        let hotkey = configuredHotkey().displayLabel

        let ready = axGranted && screenGranted && writable && (agyURL != nil) && pluginInstalled

        return DoctorReport(
            version: AppshotConstants.appVersion,
            bundle_id: bundleID,
            executable_path: execPath,
            macos_version: osVer,
            accessibility_granted: axGranted,
            screen_recording_granted: screenGranted,
            storage_dir: storageDir.path,
            storage_dir_writable: writable,
            antigravity_installed: agyURL != nil,
            antigravity_path: agyURL?.path ?? "",
            antigravity_running: agyRunning,
            plugin_installed: pluginInstalled,
            plugin_dir: pluginDir.path,
            launch_agent_installed: launchAgentInstalled,
            hotkey: hotkey,
            ready: ready
        )
    }
}
