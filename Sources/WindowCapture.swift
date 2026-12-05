import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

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

private struct AXCaptureResult: Sendable {
    var axText: String = ""
    var pageURL: String = ""
    var selectedText: String = ""
    var focusedElement: String = ""
    var windowTitle: String = ""
}

private struct ScreenshotCaptureResult: Sendable {
    var hasImage: Bool = false
    var capturedWindowOnly: Bool = false
    var width: Int? = nil
    var height: Int? = nil
    var backend: String = ""
}

private struct WindowInfo: Sendable {
    let windowID: Int
    let title: String
    let bounds: CGRect
}

public enum WindowCapture {
    private typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let axGetWindowFn: AXUIElementGetWindowFn? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let sym = dlsym(rtldDefault, "_AXUIElementGetWindow") else {
            return nil
        }
        return unsafeBitCast(sym, to: AXUIElementGetWindowFn.self)
    }()

    public static func axWindowID(for element: AXUIElement) -> Int? {
        guard let fn = axGetWindowFn else { return nil }
        var wid: CGWindowID = 0
        guard fn(element, &wid) == .success, wid > 0 else { return nil }
        return Int(wid)
    }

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

    /// Fetches multiple AX attributes in a single Mach IPC call.
    private static func axMultipleAttrs(_ elem: AXUIElement, _ attrs: [String]) -> [String: AnyObject] {
        var valuesRef: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            elem,
            attrs as CFArray,
            [],
            &valuesRef
        )
        guard status == .success, let arr = valuesRef as? [AnyObject], arr.count == attrs.count else {
            return [:]
        }
        var result: [String: AnyObject] = [:]
        for (idx, attr) in attrs.enumerated() {
            let val = arr[idx]
            // Filter out AXValue error sentinels (type .axError == 5)
            if CFGetTypeID(val) == AXValueGetTypeID() {
                let axVal = val as! AXValue
                if AXValueGetType(axVal) == .axError {
                    continue
                }
            }
            if val is NSNull { continue }
            result[attr] = val
        }
        return result
    }

    /// Fetches up to `maxCount` elements of an array-valued AX attribute without copying the entire array.
    /// Returns `[]` when the attribute is supported and empty, or `nil` when unsupported/failed.
    private static func axBoundedArray(_ elem: AXUIElement, _ attr: String, maxCount: Int) -> [AXUIElement]? {
        var count: CFIndex = 0
        let countStatus = AXUIElementGetAttributeValueCount(elem, attr as CFString, &count)
        guard countStatus == .success else {
            return nil
        }
        if count == 0 {
            return []
        }
        var valuesRef: CFArray?
        let status = AXUIElementCopyAttributeValues(
            elem,
            attr as CFString,
            0,
            CFIndex(min(Int(count), maxCount)),
            &valuesRef
        )
        guard status == .success, let arr = valuesRef as? [AXUIElement] else {
            return nil
        }
        return arr
    }

    private static func extractTrimmedString(_ obj: AnyObject?) -> String {
        guard let str = obj as? String else { return "" }
        return str.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts string, boolean, or numeric AXValue representations (e.g. checkboxes, sliders, progress bars).
    private static func extractValueString(_ obj: AnyObject?) -> String {
        guard let obj else { return "" }
        if let str = obj as? String {
            return str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if CFGetTypeID(obj) == CFBooleanGetTypeID() {
            return (obj as! Bool) ? "true" : "false"
        }
        if let num = obj as? NSNumber {
            return num.stringValue
        }
        return ""
    }

    private static func extractURLString(_ obj: AnyObject?) -> String {
        if let urlObj = obj as? URL {
            return urlObj.absoluteString
        }
        if let str = obj as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("file://") {
                return trimmed
            }
        }
        return ""
    }

    /// Enables full Accessibility DOM trees in Electron, Chromium, and Firefox apps when VoiceOver is off.
    private static func enableManualAccessibilityIfNeeded(
        appElem: AXUIElement,
        winElem: AXUIElement?,
        bundleID: String
    ) {
        var shouldEnable = AppshotCore.shouldEnableManualAccessibility(bundleID: bundleID)
        var wasSparse = false

        if !shouldEnable, let winElem {
            var count: CFIndex = 0
            if AXUIElementGetAttributeValueCount(winElem, kAXChildrenAttribute as CFString, &count) == .success,
               count <= 2 {
                shouldEnable = true
                wasSparse = true
            }
        }
        guard shouldEnable else { return }

        var enabledAny = false
        for attr in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
            if let existing = axAttr(appElem, attr) as? Bool, existing {
                continue
            }
            if AXUIElementSetAttributeValue(appElem, attr as CFString, kCFBooleanTrue) == .success {
                enabledAny = true
            }
        }
        if enabledAny && (wasSparse || AppshotCore.shouldEnableManualAccessibility(bundleID: bundleID)) {
            // Brief settle pause only when we actually flipped AX enablement on
            Thread.sleep(forTimeInterval: 0.04)
        }
    }

    /// Extracts selected text from the focused UI element using standard AX, range-parameterized AX,
    /// and WebKit text-marker parameterized AX fallbacks.
    private static func extractSelectedText(from elem: AXUIElement) -> String {
        if let direct = axString(elem, kAXSelectedTextAttribute), !direct.isEmpty {
            return direct
        }
        if let rangeVal = axAttr(elem, kAXSelectedTextRangeAttribute) {
            var outRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                elem,
                kAXStringForRangeParameterizedAttribute as CFString,
                rangeVal,
                &outRef
            ) == .success, let str = outRef as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        if let markerRange = axAttr(elem, "AXSelectedTextMarkerRange") {
            var outRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                elem,
                "AXStringForTextMarkerRange" as CFString,
                markerRange,
                &outRef
            ) == .success, let str = outRef as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return ""
    }

    private static let batchAXAttributes: [String] = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXValueAttribute,
        kAXDescriptionAttribute,
        kAXPlaceholderValueAttribute,
        kAXSelectedTextAttribute,
        "AXURL",
    ]

    private static func collectAXContext(
        appElem: AXUIElement,
        winElem: AXUIElement,
        bundleID: String,
        maxNodes: Int = AppshotConstants.defaultMaxAXNodes,
        maxChars: Int = AppshotConstants.defaultMaxAXChars
    ) -> AXCaptureResult {
        enableManualAccessibilityIfNeeded(appElem: appElem, winElem: winElem, bundleID: bundleID)

        var result = AXCaptureResult()
        if let title = axString(winElem, kAXTitleAttribute) {
            result.windowTitle = title
        }

        // Query focused UI element + selection first, verifying it still belongs to `winElem`
        // so focus changes mid-capture never disclose content from another window.
        var focusedElem: AXUIElement?
        if let rawFocused = axAttr(appElem, kAXFocusedUIElementAttribute) {
            let fElem = rawFocused as! AXUIElement
            let belongsToWindow: Bool = {
                if CFEqual(fElem, winElem) { return true }
                if let fWin = axAttr(fElem, kAXWindowAttribute) {
                    return CFEqual(fWin as! AXUIElement, winElem)
                }
                return false
            }()
            if belongsToWindow {
                focusedElem = fElem
                let fAttrs = axMultipleAttrs(fElem, batchAXAttributes)
                let fNode = AXTreeNode(
                    role: extractTrimmedString(fAttrs[kAXRoleAttribute]),
                    subrole: extractTrimmedString(fAttrs[kAXSubroleAttribute]),
                    title: extractTrimmedString(fAttrs[kAXTitleAttribute]),
                    value: extractValueString(fAttrs[kAXValueAttribute]),
                    description: extractTrimmedString(fAttrs[kAXDescriptionAttribute]),
                    placeholder: extractTrimmedString(fAttrs[kAXPlaceholderValueAttribute]),
                    url: extractURLString(fAttrs["AXURL"]),
                    isFocused: true
                )
                result.focusedElement = AppshotCore.describeAXNode(fNode)
                let sel = extractSelectedText(from: fElem)
                if !sel.isEmpty {
                    result.selectedText = sel.count > 4_000 ? String(sel.prefix(4_000)) + "..." : sel
                }
            }
        }

        var foundURL = axString(winElem, kAXDocumentAttribute) ?? ""
        var visited = 0

        func childrenFor(_ elem: AXUIElement, role: String) -> [AXUIElement] {
            switch role {
            case "AXTable", "AXOutline":
                if let visibleRows = axBoundedArray(elem, kAXVisibleRowsAttribute, maxCount: 60) {
                    return visibleRows
                }
            case "AXList", "AXScrollArea", "AXWebArea":
                if let visible = axBoundedArray(elem, kAXVisibleChildrenAttribute, maxCount: 60) {
                    return visible
                }
            default:
                break
            }
            return axBoundedArray(elem, kAXChildrenAttribute, maxCount: 60) ?? []
        }

        func buildTree(_ elem: AXUIElement, depth: Int) -> AXTreeNode? {
            guard visited < maxNodes else { return nil }
            visited += 1

            let attrs = axMultipleAttrs(elem, batchAXAttributes)
            let role = extractTrimmedString(attrs[kAXRoleAttribute])
            let subrole = extractTrimmedString(attrs[kAXSubroleAttribute])
            let title = extractTrimmedString(attrs[kAXTitleAttribute])
            let value = extractValueString(attrs[kAXValueAttribute])
            let desc = extractTrimmedString(attrs[kAXDescriptionAttribute])
            let placeholder = extractTrimmedString(attrs[kAXPlaceholderValueAttribute])
            let url = extractURLString(attrs["AXURL"])

            if foundURL.isEmpty, AppshotCore.isPageURLAXRole(role), !url.isEmpty {
                foundURL = url
            }
            if foundURL.isEmpty,
               (role == "AXTextField" || role == "AXComboBox"),
               AppshotCore.looksLikeBrowserURL(value) {
                foundURL = value
            }
            if result.selectedText.isEmpty {
                let sel = extractTrimmedString(attrs[kAXSelectedTextAttribute])
                if !sel.isEmpty {
                    result.selectedText = sel.count > 4_000 ? String(sel.prefix(4_000)) + "..." : sel
                }
            }

            let isFocused = focusedElem.map { CFEqual(elem, $0) } ?? false

            var childNodes: [AXTreeNode] = []
            if depth < 14 && visited < maxNodes {
                let rawChildren = childrenFor(elem, role: role)
                childNodes.reserveCapacity(min(rawChildren.count, 32))
                for child in rawChildren {
                    if visited >= maxNodes { break }
                    if let built = buildTree(child, depth: depth + 1) {
                        childNodes.append(built)
                    }
                }
            }

            return AXTreeNode(
                role: role,
                subrole: subrole,
                title: title,
                value: value,
                description: desc,
                placeholder: placeholder,
                url: url,
                isFocused: isFocused,
                children: childNodes
            )
        }

        if let rootNode = buildTree(winElem, depth: 0) {
            result.axText = AppshotCore.renderAXTree(
                rootNode,
                maxLineChars: AppshotConstants.defaultMaxLineChars,
                maxTotalChars: maxChars
            )
        }
        result.pageURL = foundURL
        return result
    }

    private static func findWindowInfo(pid: Int32, preferredWindowID: Int?) -> WindowInfo {
        guard pid > 0 else { return WindowInfo(windowID: 0, title: "", bounds: .zero) }
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
            return WindowInfo(windowID: preferredWindowID ?? 0, title: "", bounds: .zero)
        }

        var fallback: WindowInfo?
        for win in list {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? Int32, ownerPID == pid else {
                continue
            }
            let wid = (win[kCGWindowNumber as String] as? Int) ?? 0
            let title = (win[kCGWindowName as String] as? String) ?? ""
            let boundsDict = win[kCGWindowBounds as String] as? [String: Any]
            let x = (boundsDict?["X"] as? Double) ?? 0
            let y = (boundsDict?["Y"] as? Double) ?? 0
            let width = (boundsDict?["Width"] as? Double) ?? 0
            let height = (boundsDict?["Height"] as? Double) ?? 0
            let rect = CGRect(x: x, y: y, width: width, height: height)

            if let preferredWindowID, preferredWindowID > 0, wid == preferredWindowID {
                return WindowInfo(windowID: wid, title: title, bounds: rect)
            }

            let layer = (win[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0, width >= 50, height >= 50 else { continue }
            if fallback == nil {
                fallback = WindowInfo(windowID: wid, title: title, bounds: rect)
            }
        }
        if let fallback {
            return fallback
        }
        return WindowInfo(windowID: preferredWindowID ?? 0, title: "", bounds: .zero)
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

    private static func writePNG(_ image: CGImage, to url: URL, maxDimension: Int) -> (Bool, Int, Int) {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return (false, 0, 0)
        }
        var props: [CFString: Any] = [:]
        var outWidth = image.width
        var outHeight = image.height
        if maxDimension > 0 {
            let longest = max(image.width, image.height)
            if longest > maxDimension {
                props[kCGImageDestinationImageMaxPixelSize] = maxDimension
                let scale = Double(maxDimension) / Double(longest)
                outWidth = max(1, Int((Double(image.width) * scale).rounded()))
                outHeight = max(1, Int((Double(image.height) * scale).rounded()))
            }
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return (false, 0, 0)
        }
        _ = chmod(url.path, 0o600)
        return (true, outWidth, outHeight)
    }

    /// Reads PNG dimensions and downscales in-place if longest edge exceeds `maxDimension`.
    private static func normalizePNGOnDisk(at url: URL, maxDimension: Int) -> (Int?, Int?) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return (nil, nil)
        }
        guard maxDimension > 0, max(w, h) > maxDimension else {
            return (w, h)
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return (w, h)
        }
        let tmpURL = url.deletingLastPathComponent().appendingPathComponent(".scaled-\(UUID().uuidString).png")
        let (ok, newW, newH) = writePNG(scaled, to: tmpURL, maxDimension: 0)
        if ok {
            do {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
                _ = chmod(url.path, 0o600)
                return (newW, newH)
            } catch {
                try? FileManager.default.removeItem(at: tmpURL)
                return (w, h)
            }
        }
        try? FileManager.default.removeItem(at: tmpURL)
        return (w, h)
    }

    @available(macOS 14.0, *)
    private static func captureWithScreenCaptureKit(
        windowID: Int,
        includeShadow: Bool,
        maxDimension: Int,
        outputURL: URL
    ) -> ScreenshotCaptureResult? {
        guard windowID > 0, CGPreflightScreenCaptureAccess() else { return nil }

        let contentSem = DispatchSemaphore(value: 0)
        var matchedWindow: SCWindow?
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            matchedWindow = content?.windows.first(where: { Int($0.windowID) == windowID })
            contentSem.signal()
        }
        guard contentSem.wait(timeout: .now() + 2.5) == .success, let scWindow = matchedWindow else {
            return nil
        }

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.scalesToFit = true
        config.ignoreShadowsSingleWindow = !includeShadow

        let scaleFactor: CGFloat = {
            if #available(macOS 14.2, *) {
                return CGFloat(filter.pointPixelScale)
            }
            return NSScreen.main?.backingScaleFactor ?? 2.0
        }()
        var targetW = Int((scWindow.frame.width * scaleFactor).rounded())
        var targetH = Int((scWindow.frame.height * scaleFactor).rounded())
        if maxDimension > 0 {
            let longest = max(targetW, targetH)
            if longest > maxDimension {
                let ratio = Double(maxDimension) / Double(longest)
                targetW = max(1, Int((Double(targetW) * ratio).rounded()))
                targetH = max(1, Int((Double(targetH) * ratio).rounded()))
            }
        }
        if targetW > 0 && targetH > 0 {
            config.width = targetW
            config.height = targetH
        }

        let imgSem = DispatchSemaphore(value: 0)
        var capturedImage: CGImage?
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, _ in
            capturedImage = image
            imgSem.signal()
        }
        guard imgSem.wait(timeout: .now() + 4.0) == .success, let cgImage = capturedImage else {
            return nil
        }

        let (ok, finalW, finalH) = writePNG(cgImage, to: outputURL, maxDimension: maxDimension)
        guard ok else { return nil }

        return ScreenshotCaptureResult(
            hasImage: true,
            capturedWindowOnly: true,
            width: finalW,
            height: finalH,
            backend: "screencapturekit"
        )
    }

    private static func captureWindowScreenshot(
        windowID: Int,
        includeShadow: Bool,
        maxDimension: Int,
        allowFullscreen: Bool,
        outputURL: URL
    ) -> ScreenshotCaptureResult {
        let fm = FileManager.default

        if windowID > 0 {
            if #available(macOS 14.0, *),
               let sckResult = captureWithScreenCaptureKit(
                   windowID: windowID,
                   includeShadow: includeShadow,
                   maxDimension: maxDimension,
                   outputURL: outputURL
               ) {
                return sckResult
            }

            // Fallback: /usr/sbin/screencapture with -o (no shadow) unless shadow requested
            var args = ["-x"]
            if !includeShadow {
                args.append("-o")
            }
            args.append(contentsOf: ["-l", String(windowID), outputURL.path])
            let (rc, _) = runProcess("/usr/sbin/screencapture", args, timeoutSeconds: 8.0)
            if rc == 0,
               let attrs = try? fm.attributesOfItem(atPath: outputURL.path),
               let size = attrs[.size] as? Int,
               size > 0 {
                _ = chmod(outputURL.path, 0o600)
                let (w, h) = normalizePNGOnDisk(at: outputURL, maxDimension: maxDimension)
                return ScreenshotCaptureResult(
                    hasImage: true,
                    capturedWindowOnly: true,
                    width: w,
                    height: h,
                    backend: "screencapture"
                )
            }
        }

        if allowFullscreen {
            let (rc, _) = runProcess("/usr/sbin/screencapture", ["-x", outputURL.path], timeoutSeconds: 8.0)
            if rc == 0,
               let attrs = try? fm.attributesOfItem(atPath: outputURL.path),
               let size = attrs[.size] as? Int,
               size > 0 {
                _ = chmod(outputURL.path, 0o600)
                let (w, h) = normalizePNGOnDisk(at: outputURL, maxDimension: maxDimension)
                return ScreenshotCaptureResult(
                    hasImage: true,
                    capturedWindowOnly: false,
                    width: w,
                    height: h,
                    backend: "screencapture-fullscreen"
                )
            }
        }

        return ScreenshotCaptureResult()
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

    private static func waitForConflictingModifiersRelease(maxWaitSeconds: TimeInterval = 0.40) {
        let deadline = Date().addingTimeInterval(maxWaitSeconds)
        let conflicting: CGEventFlags = [.maskShift, .maskAlternate, .maskControl]
        while Date() < deadline {
            let current = CGEventSource.flagsState(.combinedSessionState)
            if current.intersection(conflicting).isEmpty {
                return
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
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
            preset: defaults.string(forKey: "HotkeyPreset"),
            key: defaults.string(forKey: "HotkeyKey"),
            modifiers: defaults.string(forKey: "HotkeyModifiers")
        )
    }

    public static func saveHotkeyPreset(_ preset: String) {
        let defaults = UserDefaults.standard
        defaults.set(preset, forKey: "HotkeyPreset")
        defaults.removeObject(forKey: "HotkeyKey")
        defaults.removeObject(forKey: "HotkeyModifiers")
    }

    public static func configuredMaxHistory() -> Int {
        let stored = UserDefaults.standard.integer(forKey: "MaxHistory")
        if stored >= 1 && stored <= 500 {
            return stored
        }
        return AppshotConstants.defaultMaxHistory
    }

    public static func configuredMaxImageDimension() -> Int {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "MaxImageDimension") == nil {
            return AppshotConstants.defaultMaxImageDimension
        }
        let val = defaults.integer(forKey: "MaxImageDimension")
        return max(0, min(8_192, val))
    }

    public static func configuredAutoBeam() -> Bool {
        if UserDefaults.standard.object(forKey: "AutoBeam") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "AutoBeam")
    }

    public static func configuredShutterFlash() -> Bool {
        if UserDefaults.standard.object(forKey: "ShutterFlash") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "ShutterFlash")
    }

    public static func configuredIncludeShadow() -> Bool {
        return UserDefaults.standard.bool(forKey: "IncludeWindowShadow")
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
        let startTime = CFAbsoluteTimeGetCurrent()
        let fm = FileManager.default
        let isDefaultDir = options.outputDir == nil
        let baseDir = options.outputDir ?? AppshotCore.defaultStorageDir()
        let now = Date()
        let ts = AppshotCore.formatUTCTimestamp(now)
        let epoch = Int(now.timeIntervalSince1970)
        let effectiveMaxHistory = options.maxHistory ?? configuredMaxHistory()
        let effectiveMaxDim = options.maxImageDimension ?? configuredMaxImageDimension()
        let effectiveIncludeShadow = options.includeShadow || configuredIncludeShadow()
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
        let axTrusted = AXIsProcessTrusted()

        // Step 1: Identify exact focused AXWindow + matching CGWindowID & bounds
        var appElem: AXUIElement?
        var winElem: AXUIElement?
        var axMatchedWindowID: Int?
        if axTrusted && snapshot.pid > 0 {
            let app = AXUIElementCreateApplication(snapshot.pid)
            appElem = app
            if let rawWin = axAttr(app, kAXFocusedWindowAttribute) ?? axAttr(app, kAXMainWindowAttribute) {
                let w = rawWin as! AXUIElement
                winElem = w
                axMatchedWindowID = axWindowID(for: w)
            }
        }

        let winInfo = findWindowInfo(pid: snapshot.pid, preferredWindowID: axMatchedWindowID)
        let windowID = winInfo.windowID

        // Step 2: Immediate tactile visual feedback on the captured window
        if options.showShutterFlash && winInfo.bounds.width >= 40 && winInfo.bounds.height >= 40 {
            ShutterOverlay.flash(cgWindowBounds: winInfo.bounds)
        }

        // Step 3: Run Screenshot and AX Tree extraction in parallel.
        // Only invoke AppleScript browser URL fallback if AX did not already supply a URL
        // (avoids unnecessary macOS Automation prompts and subprocess latency).
        let lock = NSLock()
        var screenshotResult = ScreenshotCaptureResult()
        var axResult = AXCaptureResult()

        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let res = captureWindowScreenshot(
                windowID: windowID,
                includeShadow: effectiveIncludeShadow,
                maxDimension: effectiveMaxDim,
                allowFullscreen: allowFullscreen,
                outputURL: imgURL
            )
            lock.lock()
            screenshotResult = res
            lock.unlock()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            var res = AXCaptureResult()
            if let app = appElem, let win = winElem {
                res = collectAXContext(appElem: app, winElem: win, bundleID: snapshot.bundleID)
            }
            if res.pageURL.isEmpty {
                res.pageURL = browserURLFallback(bundleID: snapshot.bundleID)
            }
            lock.lock()
            axResult = res
            lock.unlock()
            group.leave()
        }

        group.wait()

        let windowTitle = winInfo.title.isEmpty ? axResult.windowTitle : winInfo.title
        let pageURL = axResult.pageURL
        let isPrivate = AppshotCore.isPrivateBrowserWindow(
            bundleID: snapshot.bundleID,
            windowTitle: windowTitle
        )
        let durationMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0).rounded()))

        let meta = AppshotMeta(
            app_name: snapshot.appName,
            bundle_id: snapshot.bundleID,
            pid: snapshot.pid,
            window_id: windowID,
            window_title: windowTitle,
            url: pageURL,
            ax_trusted: axTrusted,
            ax_text: axResult.axText,
            selected_text: axResult.selectedText.isEmpty ? nil : axResult.selectedText,
            focused_element: axResult.focusedElement.isEmpty ? nil : axResult.focusedElement,
            is_private_window: isPrivate ? true : nil,
            timestamp: ts,
            captured_epoch: epoch,
            image_path: screenshotResult.hasImage ? imgURL.path : "",
            image_width: screenshotResult.width,
            image_height: screenshotResult.height,
            capture_backend: screenshotResult.backend.isEmpty ? nil : screenshotResult.backend,
            capture_duration_ms: durationMs,
            captured_window_only: screenshotResult.capturedWindowOnly
        )

        guard let metaURL = try? AppshotCore.writeMetadata(meta, captureDir: outDir, baseDir: baseDir) else {
            return nil
        }

        let latestPNGURL = baseDir.appendingPathComponent("latest.png")
        var copiedPNG = false
        if screenshotResult.hasImage, let pngData = try? Data(contentsOf: imgURL) {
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
            try? fm.removeItem(at: latestPNGURL)
        }

        AppshotCore.pruneOldCaptures(in: baseDir, keepNewest: effectiveMaxHistory, fm: fm)

        if options.beam || options.openAntigravity {
            let shouldPaste = options.beam && copiedPNG && axTrusted
            beamToAntigravity(pasteImage: shouldPaste)
        }

        return CaptureOutcome(meta: meta, metaPath: metaURL.path, hasImage: screenshotResult.hasImage)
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

        // Wait briefly so physical Shift/Option/Control keys (e.g. Double Shift) are released
        // before sending Cmd+L / Cmd+V (preventing accidental Shift+Cmd+V).
        waitForConflictingModifiersRelease(maxWaitSeconds: 0.40)

        // Let Electron focus settle, re-verifying target focus before each key event
        Thread.sleep(forTimeInterval: 0.18)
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
