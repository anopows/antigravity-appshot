import Carbon
import Darwin
import Foundation

public enum AppshotConstants {
    public static let appVersion = "0.2.0"
    public static let bundleIdentifier = "io.github.anopows.antigravity-appshot"
    public static let defaultAntigravityBundleID = "com.google.antigravity"
    public static let defaultMaxHistory = 30
    public static let defaultMaxAXNodes = 450
    public static let defaultMaxAXChars = 14_000
    public static let defaultMaxLineChars = 1_200
    public static let defaultMaxImageDimension = 2_560
    public static let managedCaptureMarker = ".appshot-managed"
}

public struct AppshotMeta: Codable, Equatable, Sendable {
    public let app_name: String
    public let bundle_id: String
    public let pid: Int32
    public let window_id: Int
    public let window_title: String
    public let url: String
    public let ax_trusted: Bool
    public let ax_text: String
    public let selected_text: String?
    public let focused_element: String?
    public let is_private_window: Bool?
    public let timestamp: String
    public let captured_epoch: Int
    public let image_path: String
    public let image_width: Int?
    public let image_height: Int?
    public let capture_backend: String?
    public let capture_duration_ms: Int?
    public let captured_window_only: Bool

    public init(
        app_name: String,
        bundle_id: String,
        pid: Int32,
        window_id: Int,
        window_title: String,
        url: String,
        ax_trusted: Bool,
        ax_text: String,
        selected_text: String? = nil,
        focused_element: String? = nil,
        is_private_window: Bool? = nil,
        timestamp: String,
        captured_epoch: Int,
        image_path: String,
        image_width: Int? = nil,
        image_height: Int? = nil,
        capture_backend: String? = nil,
        capture_duration_ms: Int? = nil,
        captured_window_only: Bool
    ) {
        self.app_name = app_name
        self.bundle_id = bundle_id
        self.pid = pid
        self.window_id = window_id
        self.window_title = window_title
        self.url = url
        self.ax_trusted = ax_trusted
        self.ax_text = ax_text
        self.selected_text = selected_text
        self.focused_element = focused_element
        self.is_private_window = is_private_window
        self.timestamp = timestamp
        self.captured_epoch = captured_epoch
        self.image_path = image_path
        self.image_width = image_width
        self.image_height = image_height
        self.capture_backend = capture_backend
        self.capture_duration_ms = capture_duration_ms
        self.captured_window_only = captured_window_only
    }
}

public struct CaptureOptions: Equatable, Sendable {
    public var beam: Bool
    public var openAntigravity: Bool
    public var copyToClipboard: Bool
    public var allowFullscreenFallback: Bool
    public var includeShadow: Bool
    public var showShutterFlash: Bool
    public var maxImageDimension: Int?
    public var outputDir: URL?
    public var maxHistory: Int?
    public var jsonOutput: Bool

    public init(
        beam: Bool = false,
        openAntigravity: Bool = false,
        copyToClipboard: Bool = true,
        allowFullscreenFallback: Bool = false,
        includeShadow: Bool = false,
        showShutterFlash: Bool = false,
        maxImageDimension: Int? = nil,
        outputDir: URL? = nil,
        maxHistory: Int? = nil,
        jsonOutput: Bool = false
    ) {
        self.beam = beam
        self.openAntigravity = openAntigravity
        self.copyToClipboard = copyToClipboard
        self.allowFullscreenFallback = allowFullscreenFallback
        self.includeShadow = includeShadow
        self.showShutterFlash = showShutterFlash
        if let maxImageDimension {
            self.maxImageDimension = max(0, min(8_192, maxImageDimension))
        } else {
            self.maxImageDimension = nil
        }
        self.outputDir = outputDir
        if let maxHistory {
            self.maxHistory = max(1, min(500, maxHistory))
        } else {
            self.maxHistory = nil
        }
        self.jsonOutput = jsonOutput
    }
}

public enum CLICommand: Equatable {
    case runApp
    case capture(CaptureOptions)
    case doctor(json: Bool)
    case checkBundle
    case version
    case help
    case error(String)
}

public enum StorageError: Error, LocalizedError {
    case notADirectory(String)
    case symlinkNotAllowed(String)
    case insecurePermissions(String)
    case ownershipMismatch(String)
    case allocationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notADirectory(let p): return "Storage path is not a directory: \(p)"
        case .symlinkNotAllowed(let p): return "Storage path cannot be a symlink: \(p)"
        case .insecurePermissions(let p): return "Storage directory must be private (0700): \(p)"
        case .ownershipMismatch(let p): return "Storage directory is not owned by the current user: \(p)"
        case .allocationFailed(let p): return "Could not allocate capture directory in: \(p)"
        }
    }
}

public enum DoubleModifierKind: String, Equatable, Sendable {
    case shift = "double-shift"
    case command = "double-command"
    case option = "double-option"

    /// Device-specific HID modifier bitmasks from IOKit/IOLLEvent.h.
    public var leftDeviceMask: UInt {
        switch self {
        case .shift: return 0x0000_0002   // NX_DEVICELSHIFTKEYMASK
        case .command: return 0x0000_0008 // NX_DEVICELCMDKEYMASK
        case .option: return 0x0000_0020  // NX_DEVICELALTKEYMASK
        }
    }

    public var rightDeviceMask: UInt {
        switch self {
        case .shift: return 0x0000_0004   // NX_DEVICERSHIFTKEYMASK
        case .command: return 0x0000_0010 // NX_DEVICERCMDKEYMASK
        case .option: return 0x0000_0040  // NX_DEVICERALTKEYMASK
        }
    }

    /// Standard device-independent modifier bits for the non-target modifiers.
    public var disallowedOtherModifierMask: UInt {
        let shiftBit: UInt = 1 << 17
        let controlBit: UInt = 1 << 18
        let optionBit: UInt = 1 << 19
        let commandBit: UInt = 1 << 20
        switch self {
        case .shift: return controlBit | optionBit | commandBit
        case .command: return shiftBit | controlBit | optionBit
        case .option: return shiftBit | controlBit | commandBit
        }
    }

    public var displayLabel: String {
        switch self {
        case .shift: return "⇧+⇧"
        case .command: return "⌘+⌘"
        case .option: return "⌥+⌥"
        }
    }

    public var descriptiveName: String {
        switch self {
        case .shift: return "Double Shift (Left⇧+Right⇧)"
        case .command: return "Double Command (Left⌘+Right⌘)"
        case .option: return "Double Option (Left⌥+Right⌥)"
        }
    }
}

public enum HotkeyMode: Equatable, Sendable {
    case doubleModifier(DoubleModifierKind)
    case keyCombo(keyCode: UInt32, modifiers: UInt32)
}

public struct HotkeySpec: Equatable, Sendable {
    public let mode: HotkeyMode
    public let displayLabel: String

    public var keyCode: UInt32 {
        if case .keyCombo(let code, _) = mode { return code }
        return 0
    }

    public var modifiers: UInt32 {
        if case .keyCombo(_, let mods) = mode { return mods }
        return 0
    }

    public static let defaultHotkey = HotkeySpec(
        mode: .doubleModifier(.shift),
        displayLabel: DoubleModifierKind.shift.displayLabel
    )

    public static let fallbackKeyCombo = HotkeySpec(
        mode: .keyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey)),
        displayLabel: "⌃⌥A"
    )

    public static func doubleModifier(_ kind: DoubleModifierKind) -> HotkeySpec {
        HotkeySpec(mode: .doubleModifier(kind), displayLabel: kind.displayLabel)
    }

    public static func parseDoubleModifier(_ raw: String?) -> DoubleModifierKind? {
        guard let raw else { return nil }
        let normalized = raw
            .lowercased()
            .filter { $0.isLetter || $0 == "+" }
        switch normalized {
        case "doubleshift", "leftshift+rightshift", "shift+shift", "bothshift":
            return .shift
        case "doublecommand", "doublecmd", "leftcommand+rightcommand", "leftcmd+rightcmd", "command+command", "cmd+cmd", "bothcommand":
            return .command
        case "doubleoption", "doublealt", "leftoption+rightoption", "leftalt+rightalt", "option+option", "alt+alt", "bothoption":
            return .option
        default:
            return nil
        }
    }

    public static func parse(preset: String? = nil, key: String?, modifiers: String?) -> HotkeySpec {
        let trimmedKey = key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let trimmedMods = modifiers?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""

        // Explicit custom HotkeyKey/HotkeyModifiers override any previously saved menu preset.
        if !trimmedKey.isEmpty || !trimmedMods.isEmpty {
            if let kind = parseDoubleModifier(trimmedKey) {
                return .doubleModifier(kind)
            }
            let effectiveKey = trimmedKey.isEmpty ? "a" : trimmedKey
            let keyMap: [String: (UInt32, String)] = [
                "a": (UInt32(kVK_ANSI_A), "A"), "b": (UInt32(kVK_ANSI_B), "B"),
                "c": (UInt32(kVK_ANSI_C), "C"), "d": (UInt32(kVK_ANSI_D), "D"),
                "e": (UInt32(kVK_ANSI_E), "E"), "f": (UInt32(kVK_ANSI_F), "F"),
                "g": (UInt32(kVK_ANSI_G), "G"), "h": (UInt32(kVK_ANSI_H), "H"),
                "i": (UInt32(kVK_ANSI_I), "I"), "j": (UInt32(kVK_ANSI_J), "J"),
                "k": (UInt32(kVK_ANSI_K), "K"), "l": (UInt32(kVK_ANSI_L), "L"),
                "m": (UInt32(kVK_ANSI_M), "M"), "n": (UInt32(kVK_ANSI_N), "N"),
                "o": (UInt32(kVK_ANSI_O), "O"), "p": (UInt32(kVK_ANSI_P), "P"),
                "q": (UInt32(kVK_ANSI_Q), "Q"), "r": (UInt32(kVK_ANSI_R), "R"),
                "s": (UInt32(kVK_ANSI_S), "S"), "t": (UInt32(kVK_ANSI_T), "T"),
                "u": (UInt32(kVK_ANSI_U), "U"), "v": (UInt32(kVK_ANSI_V), "V"),
                "w": (UInt32(kVK_ANSI_W), "W"), "x": (UInt32(kVK_ANSI_X), "X"),
                "y": (UInt32(kVK_ANSI_Y), "Y"), "z": (UInt32(kVK_ANSI_Z), "Z"),
                "0": (UInt32(kVK_ANSI_0), "0"), "1": (UInt32(kVK_ANSI_1), "1"),
                "2": (UInt32(kVK_ANSI_2), "2"), "3": (UInt32(kVK_ANSI_3), "3"),
                "4": (UInt32(kVK_ANSI_4), "4"), "5": (UInt32(kVK_ANSI_5), "5"),
                "6": (UInt32(kVK_ANSI_6), "6"), "7": (UInt32(kVK_ANSI_7), "7"),
                "8": (UInt32(kVK_ANSI_8), "8"), "9": (UInt32(kVK_ANSI_9), "9"),
            ]

            guard let (code, keyDisplay) = keyMap[effectiveKey] else {
                return .fallbackKeyCombo
            }

            let rawMods = (trimmedMods.isEmpty ? "control+option" : trimmedMods)
                .split(whereSeparator: { $0 == "+" || $0 == "," || $0 == " " })
                .map(String.init)

            var modMask: UInt32 = 0
            var modSymbols: [String] = []
            if rawMods.contains("control") || rawMods.contains("ctrl") {
                modMask |= UInt32(controlKey)
                modSymbols.append("⌃")
            }
            if rawMods.contains("option") || rawMods.contains("alt") {
                modMask |= UInt32(optionKey)
                modSymbols.append("⌥")
            }
            if rawMods.contains("shift") {
                modMask |= UInt32(shiftKey)
                modSymbols.append("⇧")
            }
            if rawMods.contains("command") || rawMods.contains("cmd") {
                modMask |= UInt32(cmdKey)
                modSymbols.append("⌘")
            }

            guard modMask != 0 else {
                return .fallbackKeyCombo
            }

            return HotkeySpec(
                mode: .keyCombo(keyCode: code, modifiers: modMask),
                displayLabel: modSymbols.joined() + keyDisplay
            )
        }

        if let kind = parseDoubleModifier(preset) {
            return .doubleModifier(kind)
        }
        if let preset = preset?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !preset.isEmpty {
            if preset == "ctrl+opt+a" || preset == "control+option+a" {
                return .fallbackKeyCombo
            }
            if preset == "ctrl+opt+s" || preset == "control+option+s" {
                return HotkeySpec(
                    mode: .keyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey)),
                    displayLabel: "⌃⌥S"
                )
            }
        }

        return .defaultHotkey
    }
}

/// Pure, testable state machine for simultaneous Left+Right modifier chords
/// (e.g. Left Shift + Right Shift). Rejects chords when another modifier is held
/// or when a non-modifier key was pressed between the first and second modifier
/// (preventing false triggers during fast touch-typing).
public struct DoubleModifierChordTracker: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case oneDown(startedAt: Double)
        case fired
        case cancelled
    }

    public let kind: DoubleModifierKind
    public private(set) var state: State = .idle

    public init(kind: DoubleModifierKind) {
        self.kind = kind
    }

    /// Processes a flagsChanged event and returns `true` when the chord triggers.
    public mutating func handleFlagsChanged(
        rawModifierFlags: UInt,
        timestamp: Double,
        nonModifierKeyPressedBetween: (_ after: Double, _ before: Double) -> Bool
    ) -> Bool {
        let leftDown = (rawModifierFlags & kind.leftDeviceMask) != 0
        let rightDown = (rawModifierFlags & kind.rightDeviceMask) != 0
        let otherModDown = (rawModifierFlags & kind.disallowedOtherModifierMask) != 0

        if !leftDown && !rightDown {
            state = .idle
            return false
        }

        if otherModDown {
            state = .cancelled
            return false
        }

        if leftDown && rightDown {
            switch state {
            case .idle:
                // Simultaneous hardware scan (both arrived in the same flags event)
                state = .fired
                return true
            case .oneDown(let startedAt):
                if nonModifierKeyPressedBetween(startedAt, timestamp) {
                    state = .cancelled
                    return false
                }
                state = .fired
                return true
            case .fired, .cancelled:
                return false
            }
        }

        // Exactly one side of the target modifier is down.
        switch state {
        case .idle:
            state = .oneDown(startedAt: timestamp)
        case .oneDown, .fired, .cancelled:
            break
        }
        return false
    }

    public mutating func reset() {
        state = .idle
    }
}

/// Structured Accessibility tree node used for pruning, flattening, and LLM-readable rendering.
public struct AXTreeNode: Equatable, Sendable {
    public var role: String
    public var subrole: String
    public var title: String
    public var value: String
    public var description: String
    public var placeholder: String
    public var url: String
    public var isFocused: Bool
    public var children: [AXTreeNode]

    public init(
        role: String,
        subrole: String = "",
        title: String = "",
        value: String = "",
        description: String = "",
        placeholder: String = "",
        url: String = "",
        isFocused: Bool = false,
        children: [AXTreeNode] = []
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.value = value
        self.description = description
        self.placeholder = placeholder
        self.url = url
        self.isFocused = isFocused
        self.children = children
    }
}

public enum AppshotCore {
    public static func currentHomeDirectory(
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let home = env["HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static func defaultStorageDir(
        env: [String: String] = ProcessInfo.processInfo.environment,
        homeDir: URL? = nil
    ) -> URL {
        let resolvedHome = homeDir ?? currentHomeDirectory(env: env)
        if let override = env["ANTIGRAVITY_APPSHOT_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            let expanded: String
            if override == "~" {
                expanded = resolvedHome.path
            } else if override.hasPrefix("~/") {
                expanded = resolvedHome.appendingPathComponent(String(override.dropFirst(2))).path
            } else {
                expanded = (override as NSString).expandingTildeInPath
            }
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return resolvedHome.appendingPathComponent(".gemini/appshots", isDirectory: true)
    }

    public static func formatUTCTimestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    public static func looksLikeBrowserURL(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.contains("\n") else {
            return false
        }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed.count > 10
        }
        let lower = trimmed.lowercased()
        let hints = [".com/", ".org/", ".dev/", ".io/", ".net/", ".ai/", ".edu/", ".gov/", "localhost:"]
        return hints.contains(where: { lower.contains($0) })
    }

    public static func isPageURLAXRole(_ role: String) -> Bool {
        switch role {
        case "AXWebArea", "AXWindow", "AXDocument", "AXTextField", "AXComboBox":
            return true
        default:
            return false
        }
    }

    /// Bundle IDs known to be Electron, Chromium, or Gecko apps that keep their
    /// full Accessibility DOM disabled until AXManualAccessibility / AXEnhancedUserInterface is set.
    public static func shouldEnableManualAccessibility(bundleID: String) -> Bool {
        let lower = bundleID.lowercased()
        let exact: Set<String> = [
            "com.google.chrome",
            "com.google.chrome.canary",
            "com.google.chrome.beta",
            "com.brave.browser",
            "company.thebrowser.browser",
            "com.microsoft.edgemac",
            "com.vivaldi.vivaldi",
            "com.operasoftware.opera",
            "org.mozilla.firefox",
            "org.mozilla.firefoxdeveloperedition",
            "app.zen-browser.zen",
            "com.microsoft.vscode",
            "com.microsoft.vscodeinsiders",
            "com.todesktop.230313mzl4w4u92", // Cursor
            "com.google.antigravity",
            "com.tinyspeck.slackmacgap",
            "com.hnc.discord",
            "notion.id",
            "com.figma.desktop",
            "com.linear",
            "md.obsidian",
            "com.spotify.client",
            "net.whatsapp.whatsapp",
            "com.postmanlabs.mac",
            "com.openai.chat",
            "com.anthropic.claudefordesktop",
        ]
        if exact.contains(lower) {
            return true
        }
        return lower.contains("electron") || lower.contains("chromium") || lower.contains("chrome")
    }

    /// Detects Incognito / Private Browsing browser windows using browser-appended title suffixes
    /// (avoiding false positives when an ordinary webpage's title mentions words like "Incognito").
    public static func isPrivateBrowserWindow(bundleID: String, windowTitle: String) -> Bool {
        let lowerTitle = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowerTitle.isEmpty else { return false }

        let browserHint = appleScriptForBrowserURL(bundleID: bundleID) != nil
            || bundleID.lowercased().contains("firefox")
            || bundleID.lowercased().contains("zen-browser")
            || bundleID.lowercased().contains("opera")
            || bundleID.lowercased().contains("chrome")
            || bundleID.lowercased().contains("safari")
        guard browserHint else { return false }

        let exactTitles: Set<String> = [
            "private browsing",
            "new incognito tab",
            "privates surfen",
            "navigation privée",
        ]
        if exactTitles.contains(lowerTitle) {
            return true
        }

        let suffixes = [
            " (incognito)",
            " - incognito",
            " — incognito",
            " (private)",
            " - private",
            " — private",
            " (private browsing)",
            " - private browsing",
            " — private browsing",
            " - inprivate",
            " — inprivate",
            " [inprivate]",
            " (privates surfen)",
            " - privates surfen",
            " — privates surfen",
            " (privater modus)",
            " (navigation privée)",
            " — navigation privée",
            " (navegación privada)",
            " (navigazione in incognito)",
            " (gizli gezinti)",
        ]
        return suffixes.contains(where: { lowerTitle.hasSuffix($0) })
    }

    /// Trims noisy query parameters / fragments from inline AX link URLs to save token budget
    /// while preserving scheme, host, and path.
    public static func shortenInlineURL(_ raw: String, maxLength: Int = 96) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength else { return trimmed }
        guard var comps = URLComponents(string: trimmed), comps.host != nil else {
            return String(trimmed.prefix(maxLength)) + "..."
        }
        if comps.query != nil || comps.fragment != nil {
            comps.query = nil
            comps.fragment = nil
            if let stripped = comps.string {
                if stripped.count <= maxLength {
                    return stripped + "?…"
                }
                return String(stripped.prefix(maxLength)) + "..."
            }
        }
        return String(trimmed.prefix(maxLength)) + "..."
    }

    public static func appleScriptForBrowserURL(bundleID: String) -> String? {
        switch bundleID {
        case "com.google.Chrome":
            return "tell application \"Google Chrome\" to get URL of active tab of front window"
        case "com.google.Chrome.canary":
            return "tell application \"Google Chrome Canary\" to get URL of active tab of front window"
        case "com.brave.Browser":
            return "tell application \"Brave Browser\" to get URL of active tab of front window"
        case "company.thebrowser.Browser":
            return "tell application \"Arc\" to get URL of active tab of front window"
        case "com.microsoft.edgemac":
            return "tell application \"Microsoft Edge\" to get URL of active tab of front window"
        case "com.vivaldi.Vivaldi":
            return "tell application \"Vivaldi\" to get URL of active tab of front window"
        case "com.apple.Safari":
            return "tell application \"Safari\" to get URL of current tab of front window"
        case "com.apple.SafariTechnologyPreview":
            return "tell application \"Safari Technology Preview\" to get URL of current tab of front window"
        case "com.kagi.kagimacOS":
            return "tell application \"Orion\" to get URL of current tab of front window"
        default:
            return nil
        }
    }

    public static func deduplicateAndClipLines(
        _ candidates: [String],
        maxLineChars: Int = AppshotConstants.defaultMaxLineChars,
        maxTotalChars: Int = AppshotConstants.defaultMaxAXChars
    ) -> String {
        var lines: [String] = []
        var seen = Set<String>()
        var totalChars = 0

        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            let clipped = trimmed.count > maxLineChars
                ? String(trimmed.prefix(maxLineChars)) + "..."
                : trimmed
            lines.append(clipped)
            totalChars += clipped.count + 1
            if totalChars >= maxTotalChars {
                break
            }
        }

        return lines.joined(separator: "\n")
    }

    /// Formats a single AX node's concise label for focused-element metadata or tree rendering.
    public static func describeAXNode(_ node: AXTreeNode, maxLineChars: Int = 240) -> String {
        let tag = compactRoleTag(role: node.role, subrole: node.subrole)
        let primary = firstMeaningfulText(in: [node.title, node.value, node.description, node.placeholder])
        var parts: [String] = []
        if !tag.isEmpty {
            parts.append("[\(tag)]")
        }
        if !primary.isEmpty {
            parts.append(clipSingleLine(primary, maxChars: maxLineChars))
        }
        if !node.value.isEmpty && node.value != primary && isValueBearingRole(node.role) {
            parts.append("= \(clipSingleLine(node.value, maxChars: maxLineChars))")
        }
        if !node.url.isEmpty && (node.role == "AXLink" || node.role == "AXWebArea") {
            parts.append("(\(shortenInlineURL(node.url)))")
        }
        if node.isFocused {
            parts.append("[focused]")
        }
        return parts.joined(separator: " ")
    }

    /// Transforms a raw AXTreeNode hierarchy (pruning non-descriptive div-soup wrappers,
    /// flattening child static text into interactive controls, deduplicating repetitive siblings)
    /// and renders an indented, LLM-friendly tree capped to `maxTotalChars`.
    public static func renderAXTree(
        _ root: AXTreeNode,
        maxLineChars: Int = AppshotConstants.defaultMaxLineChars,
        maxTotalChars: Int = AppshotConstants.defaultMaxAXChars
    ) -> String {
        let prunedRoots = pruneAndFlatten(root)
        var lines: [String] = []
        var totalChars = 0
        var lastLine = ""

        func emit(_ node: AXTreeNode, depth: Int) {
            guard totalChars < maxTotalChars else { return }
            let clampedDepth = min(depth, 8)
            let lineText = renderNodeLine(node, maxLineChars: maxLineChars)

            var nextDepth = depth
            if !lineText.isEmpty && lineText != lastLine {
                let indent = String(repeating: "  ", count: clampedDepth)
                let fullLine = indent + lineText
                if totalChars + fullLine.count + 1 > maxTotalChars && !lines.isEmpty {
                    totalChars = maxTotalChars
                    return
                }
                lines.append(fullLine)
                lastLine = lineText
                totalChars += fullLine.count + 1
                nextDepth = depth + 1
            }

            for child in node.children {
                if totalChars >= maxTotalChars { break }
                emit(child, depth: nextDepth)
            }
        }

        for r in prunedRoots {
            if totalChars >= maxTotalChars { break }
            emit(r, depth: 0)
        }

        return lines.joined(separator: "\n")
    }

    private static func isStructuralWrapperRole(_ role: String) -> Bool {
        switch role {
        case "AXGroup", "AXGenericElement", "AXScrollArea", "AXSplitGroup",
             "AXLayoutArea", "AXLayoutItem", "AXUnknown", "AXMatte", "AXScrollBar":
            return true
        default:
            return false
        }
    }

    private static func isFlattenableInteractiveRole(_ role: String) -> Bool {
        switch role {
        case "AXButton", "AXLink", "AXMenuItem", "AXCheckBox", "AXRadioButton",
             "AXTab", "AXMenuButton", "AXPopUpButton", "AXHeading", "AXCell":
            return true
        default:
            return false
        }
    }

    private static func isValueBearingRole(_ role: String) -> Bool {
        switch role {
        case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField",
             "AXSlider", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXProgressIndicator":
            return true
        default:
            return false
        }
    }

    private static func compactRoleTag(role: String, subrole: String) -> String {
        if subrole == "AXSearchField" { return "SearchField" }
        switch role {
        case "AXStaticText": return ""
        case "AXHeading": return "Heading"
        case "AXButton": return "Button"
        case "AXLink": return "Link"
        case "AXTextField": return "TextField"
        case "AXTextArea": return "TextArea"
        case "AXComboBox": return "ComboBox"
        case "AXCheckBox": return "CheckBox"
        case "AXRadioButton": return "Radio"
        case "AXPopUpButton": return "Dropdown"
        case "AXTab", "AXRadioGroup": return role == "AXTab" ? "Tab" : "Tabs"
        case "AXTabGroup": return "TabGroup"
        case "AXMenuItem": return "MenuItem"
        case "AXMenuButton": return "MenuButton"
        case "AXToolbar": return "Toolbar"
        case "AXTable", "AXOutline": return "Table"
        case "AXRow": return "Row"
        case "AXCell": return "Cell"
        case "AXList": return "List"
        case "AXImage": return "Image"
        case "AXWebArea": return "WebArea"
        case "AXWindow": return "Window"
        case "AXSheet": return "Sheet"
        case "AXPopover": return "Popover"
        default:
            if role.hasPrefix("AX") {
                return String(role.dropFirst(2))
            }
            return role
        }
    }

    private static func normalizeText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // Collapse runs of internal whitespace/newlines for single-line tree readability
        let components = trimmed.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return components.joined(separator: " ")
    }

    private static func clipSingleLine(_ text: String, maxChars: Int) -> String {
        let normalized = normalizeText(text)
        guard normalized.count > maxChars else { return normalized }
        return String(normalized.prefix(maxChars)) + "..."
    }

    private static func firstMeaningfulText(in values: [String]) -> String {
        for v in values {
            let norm = normalizeText(v)
            if norm.count >= 2 {
                return norm
            }
        }
        for v in values {
            let norm = normalizeText(v)
            if !norm.isEmpty {
                return norm
            }
        }
        return ""
    }

    private static func collectLeafTexts(_ nodes: [AXTreeNode]) -> [String] {
        var result: [String] = []
        for n in nodes {
            let own = firstMeaningfulText(in: [n.title, n.value, n.description])
            if !own.isEmpty && (n.role == "AXStaticText" || isStructuralWrapperRole(n.role)) {
                result.append(own)
            }
            if !n.children.isEmpty {
                result.append(contentsOf: collectLeafTexts(n.children))
            }
        }
        return result
    }

    private static func allDescendantsAreTextOrWrappers(_ nodes: [AXTreeNode]) -> Bool {
        for n in nodes {
            if n.role != "AXStaticText" && !isStructuralWrapperRole(n.role) {
                return false
            }
            if !allDescendantsAreTextOrWrappers(n.children) {
                return false
            }
        }
        return true
    }

    private static func pruneAndFlatten(_ node: AXTreeNode) -> [AXTreeNode] {
        var n = node
        n.title = normalizeText(n.title)
        n.value = normalizeText(n.value)
        n.description = normalizeText(n.description)
        n.placeholder = normalizeText(n.placeholder)

        // Recursively transform children first
        var transformedChildren: [AXTreeNode] = []
        for child in n.children {
            transformedChildren.append(contentsOf: pruneAndFlatten(child))
        }

        // Deduplicate adjacent identical static text leaves by their full rendered text and focus state
        var dedupedChildren: [AXTreeNode] = []
        for child in transformedChildren {
            if child.role == "AXStaticText",
               let prev = dedupedChildren.last,
               prev.role == "AXStaticText",
               prev.children.isEmpty,
               child.children.isEmpty,
               prev.isFocused == child.isFocused {
                let prevText = firstMeaningfulText(in: [prev.title, prev.value, prev.description, prev.placeholder])
                let childText = firstMeaningfulText(in: [child.title, child.value, child.description, child.placeholder])
                if !prevText.isEmpty && prevText == childText {
                    continue
                }
            }
            dedupedChildren.append(child)
        }
        n.children = dedupedChildren

        // Stage 1: Flatten child static text into interactive ancestors (buttons, links, headings, cells)
        if isFlattenableInteractiveRole(n.role), !n.children.isEmpty, allDescendantsAreTextOrWrappers(n.children) {
            let leafTexts = collectLeafTexts(n.children)
            var merged: [String] = []
            var seen = Set<String>()
            for t in [n.title, n.description] + leafTexts where !t.isEmpty {
                if !seen.contains(t) {
                    seen.insert(t)
                    merged.append(t)
                }
            }
            if !merged.isEmpty {
                n.title = merged.joined(separator: " ")
                n.children = []
            }
        }

        // Stage 2: Prune non-descriptive structural wrappers (div-soup)
        let hasOwnText = !firstMeaningfulText(in: [n.title, n.value, n.description, n.placeholder]).isEmpty
        if isStructuralWrapperRole(n.role) && !hasOwnText && !n.isFocused {
            return n.children
        }

        // Drop completely empty leaf nodes unless focused
        if !hasOwnText && n.url.isEmpty && n.children.isEmpty && !n.isFocused {
            return []
        }

        return [n]
    }

    private static func renderNodeLine(_ node: AXTreeNode, maxLineChars: Int) -> String {
        let tag = compactRoleTag(role: node.role, subrole: node.subrole)
        let primary = firstMeaningfulText(in: [node.title, node.value, node.description, node.placeholder])

        // For plain static text, emit bare text without brackets
        if node.role == "AXStaticText" {
            guard primary.count >= 2 || node.isFocused else { return "" }
            let clipped = clipSingleLine(primary, maxChars: maxLineChars)
            return node.isFocused ? "\(clipped) [focused]" : clipped
        }

        // Skip generic containers that only repeat no text even if kept as grouping
        if isStructuralWrapperRole(node.role) && primary.isEmpty && !node.isFocused {
            return ""
        }

        var parts: [String] = []
        if !tag.isEmpty {
            parts.append("[\(tag)]")
        }
        if !primary.isEmpty {
            parts.append(clipSingleLine(primary, maxChars: maxLineChars))
        }
        if !node.value.isEmpty && node.value != primary && isValueBearingRole(node.role) {
            parts.append("= \(clipSingleLine(node.value, maxChars: maxLineChars))")
        }
        if !node.description.isEmpty && node.description != primary && node.description != node.value && parts.count <= 2 {
            parts.append("— \(clipSingleLine(node.description, maxChars: min(maxLineChars, 160)))")
        }
        if !node.url.isEmpty && (node.role == "AXLink" || node.role == "AXWebArea") {
            parts.append("(\(shortenInlineURL(node.url)))")
        }
        if node.isFocused {
            parts.append("[focused]")
        }
        return parts.joined(separator: " ")
    }

    public static func validatePrivateDirectory(
        _ dir: URL,
        createIfMissing: Bool,
        tightenExistingPermissions: Bool,
        fm: FileManager = .default
    ) throws {
        var st = stat()
        let exists = lstat(dir.path, &st) == 0

        if !exists {
            guard createIfMissing else {
                throw StorageError.notADirectory(dir.path)
            }
            try fm.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            // Enforce 0o700 explicitly in case umask or intermediate creation varied
            _ = chmod(dir.path, 0o700)
            guard lstat(dir.path, &st) == 0 else {
                throw StorageError.notADirectory(dir.path)
            }
        }

        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw StorageError.symlinkNotAllowed(dir.path)
        }
        if fileType != S_IFDIR {
            throw StorageError.notADirectory(dir.path)
        }
        if st.st_uid != getuid() {
            throw StorageError.ownershipMismatch(dir.path)
        }

        var perms = st.st_mode & 0o777
        if (perms & 0o077) != 0 {
            if tightenExistingPermissions {
                guard chmod(dir.path, 0o700) == 0 else {
                    throw StorageError.insecurePermissions(dir.path)
                }
                guard lstat(dir.path, &st) == 0 else {
                    throw StorageError.insecurePermissions(dir.path)
                }
                perms = st.st_mode & 0o777
            }
            if (perms & 0o077) != 0 {
                throw StorageError.insecurePermissions(dir.path)
            }
        }
    }

    public static func ensurePrivateDirectory(
        _ dir: URL,
        tightenExistingPermissions: Bool = false,
        fm: FileManager = .default
    ) throws {
        try validatePrivateDirectory(
            dir,
            createIfMissing: true,
            tightenExistingPermissions: tightenExistingPermissions,
            fm: fm
        )
    }

    public static func allocateCaptureDirectory(
        baseDir: URL,
        timestamp: String,
        tightenExistingPermissions: Bool = false,
        fm: FileManager = .default
    ) throws -> URL {
        try ensurePrivateDirectory(
            baseDir,
            tightenExistingPermissions: tightenExistingPermissions,
            fm: fm
        )

        for suffix in 0..<1000 {
            let name = suffix == 0 ? timestamp : "\(timestamp)-\(suffix)"
            let candidate = baseDir.appendingPathComponent(name, isDirectory: true)
            if Darwin.mkdir(candidate.path, 0o700) == 0 {
                let markerURL = candidate.appendingPathComponent(AppshotConstants.managedCaptureMarker)
                let markerData = Data((AppshotConstants.bundleIdentifier + "\n").utf8)
                try markerData.write(to: markerURL, options: .atomic)
                _ = chmod(markerURL.path, 0o600)
                return candidate
            }
            if errno == EEXIST {
                continue
            }
            throw StorageError.allocationFailed(candidate.path)
        }
        throw StorageError.allocationFailed(baseDir.path)
    }

    public static func writeMetadata(
        _ meta: AppshotMeta,
        captureDir: URL,
        baseDir: URL
    ) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(meta)
        let metaURL = captureDir.appendingPathComponent("meta.json")
        let latestURL = baseDir.appendingPathComponent("latest.json")
        try data.write(to: metaURL, options: .atomic)
        _ = chmod(metaURL.path, 0o600)
        try data.write(to: latestURL, options: .atomic)
        _ = chmod(latestURL.path, 0o600)
        return metaURL
    }

    public static func isManagedCaptureDirectory(_ dir: URL, fm: FileManager = .default) -> Bool {
        guard isTimestampCaptureFolder(dir.lastPathComponent) else {
            return false
        }
        var st = stat()
        guard lstat(dir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            return false
        }
        let markerPath = dir.appendingPathComponent(AppshotConstants.managedCaptureMarker).path
        guard fm.fileExists(atPath: markerPath) else {
            return false
        }
        let metaURL = dir.appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: metaURL),
              (try? JSONDecoder().decode(AppshotMeta.self, from: data)) != nil else {
            return false
        }
        return true
    }

    @discardableResult
    public static func pruneOldCaptures(
        in baseDir: URL,
        keepNewest: Int = AppshotConstants.defaultMaxHistory,
        fm: FileManager = .default
    ) -> Int {
        let limit = max(1, keepNewest)
        guard let items = try? fm.contentsOfDirectory(
            at: baseDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        let tsDirs = items.filter { isManagedCaptureDirectory($0, fm: fm) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }

        guard tsDirs.count > limit else { return 0 }
        var removed = 0
        for old in tsDirs.dropFirst(limit) {
            if (try? fm.removeItem(at: old)) != nil {
                removed += 1
            }
        }
        return removed
    }

    public static func isTimestampCaptureFolder(_ name: String) -> Bool {
        // Matches YYYYMMDDTHHMMSSZ or YYYYMMDDTHHMMSSZ-N
        guard name.count >= 16 else { return false }
        let prefix = name.prefix(16)
        let chars = Array(prefix)
        guard chars[8] == "T", chars[15] == "Z" else { return false }
        for (idx, ch) in chars.enumerated() where idx != 8 && idx != 15 {
            if !ch.isNumber { return false }
        }
        if name.count == 16 { return true }
        let rest = name.dropFirst(16)
        guard rest.first == "-" else { return false }
        let digits = rest.dropFirst()
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }

    public static func parseCLIArguments(_ args: [String]) -> CLICommand {
        // Filter out macOS LaunchServices process serial number flag (-psn_...)
        let filtered = args.filter { !$0.hasPrefix("-psn_") }
        if filtered.isEmpty {
            return .runApp
        }

        var modeCapture = false
        var modeDoctor = false
        var modeCheckBundle = false
        var noClipboard = false
        var options = CaptureOptions()
        var i = 0

        while i < filtered.count {
            let arg = filtered[i]
            switch arg {
            case "--help", "-h":
                return .help
            case "--version", "-v":
                return .version
            case "--check-bundle":
                modeCheckBundle = true
            case "--doctor":
                modeDoctor = true
            case "--capture":
                modeCapture = true
            case "--beam":
                modeCapture = true
                options.beam = true
                options.openAntigravity = true
            case "--open":
                modeCapture = true
                options.openAntigravity = true
            case "--no-clipboard":
                modeCapture = true
                noClipboard = true
            case "--allow-fullscreen-fallback":
                modeCapture = true
                options.allowFullscreenFallback = true
            case "--include-shadow":
                modeCapture = true
                options.includeShadow = true
            case "--flash":
                modeCapture = true
                options.showShutterFlash = true
            case "--max-dimension":
                guard i + 1 < filtered.count, let dim = Int(filtered[i + 1]), dim >= 0 else {
                    return .error("Invalid integer after --max-dimension (use 0 for full native resolution)")
                }
                i += 1
                options.maxImageDimension = max(0, min(8_192, dim))
                modeCapture = true
            case "--json":
                options.jsonOutput = true
            case "--output-dir":
                guard i + 1 < filtered.count else {
                    return .error("Missing value after --output-dir")
                }
                i += 1
                let expanded = (filtered[i] as NSString).expandingTildeInPath
                options.outputDir = URL(fileURLWithPath: expanded, isDirectory: true)
                modeCapture = true
            case "--max-history":
                guard i + 1 < filtered.count, let count = Int(filtered[i + 1]), count >= 1 else {
                    return .error("Invalid integer after --max-history")
                }
                i += 1
                options.maxHistory = max(1, min(500, count))
                modeCapture = true
            default:
                return .error("Unknown argument: \(arg)")
            }
            i += 1
        }

        if noClipboard {
            options.copyToClipboard = false
        }

        if modeCheckBundle {
            return .checkBundle
        }
        if modeDoctor {
            return .doctor(json: options.jsonOutput)
        }
        if modeCapture {
            return .capture(options)
        }
        return .runApp
    }

    public static var usageText: String {
        """
        Antigravity Appshot \(AppshotConstants.appVersion) — Native macOS window capture & context beaming for Antigravity

        Usage:
          AntigravityAppshot                        Launch the menu-bar helper (default hotkey: ⇧+⇧ Double Shift)
          AntigravityAppshot --capture [options]    Capture the frontmost window once and exit
          AntigravityAppshot --doctor [--json]      Check macOS permissions, Antigravity app, and plugin status
          AntigravityAppshot --check-bundle         Verify the installed app bundle integrity
          AntigravityAppshot --version              Print version
          AntigravityAppshot --help                 Show this help

        Capture options:
          --beam                       Capture, copy PNG, activate Antigravity, focus composer (⌘L), and paste (⌘V)
          --open                       Activate Antigravity after capture without auto-pasting
          --no-clipboard               Save files without modifying the macOS clipboard (disables auto-paste)
          --allow-fullscreen-fallback  Fall back to full-display capture if window-only capture is unavailable
          --include-shadow             Include the macOS window drop shadow in the PNG
          --max-dimension <px>         Cap longest image edge in pixels (default: 2560, 0 = full Retina)
          --flash                      Show the subtle window shutter flash overlay during capture
          --output-dir <dir>           Write captures to private (0700) <dir> instead of ~/.gemini/appshots
          --max-history <n>            Keep newest <n> managed capture folders (default: MaxHistory setting or 30)
          --json                       Print captured metadata JSON to stdout
        """
    }
}
