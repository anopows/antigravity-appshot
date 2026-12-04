import Carbon
import Darwin
import Foundation

public enum AppshotConstants {
    public static let appVersion = "0.1.0"
    public static let bundleIdentifier = "io.github.anopows.antigravity-appshot"
    public static let defaultAntigravityBundleID = "com.google.antigravity"
    public static let defaultMaxHistory = 30
    public static let defaultMaxAXNodes = 350
    public static let defaultMaxAXChars = 14_000
    public static let defaultMaxLineChars = 1_200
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
    public let timestamp: String
    public let captured_epoch: Int
    public let image_path: String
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
        timestamp: String,
        captured_epoch: Int,
        image_path: String,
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
        self.timestamp = timestamp
        self.captured_epoch = captured_epoch
        self.image_path = image_path
        self.captured_window_only = captured_window_only
    }
}

public struct CaptureOptions: Equatable, Sendable {
    public var beam: Bool
    public var openAntigravity: Bool
    public var copyToClipboard: Bool
    public var allowFullscreenFallback: Bool
    public var outputDir: URL?
    public var maxHistory: Int?
    public var jsonOutput: Bool

    public init(
        beam: Bool = false,
        openAntigravity: Bool = false,
        copyToClipboard: Bool = true,
        allowFullscreenFallback: Bool = false,
        outputDir: URL? = nil,
        maxHistory: Int? = nil,
        jsonOutput: Bool = false
    ) {
        self.beam = beam
        self.openAntigravity = openAntigravity
        self.copyToClipboard = copyToClipboard
        self.allowFullscreenFallback = allowFullscreenFallback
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

public struct HotkeySpec: Equatable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let displayLabel: String

    public static let defaultHotkey = HotkeySpec(
        keyCode: UInt32(kVK_ANSI_S),
        modifiers: UInt32(controlKey | optionKey),
        displayLabel: "⌃⌥S"
    )

    public static func parse(key: String?, modifiers: String?) -> HotkeySpec {
        let normalizedKey = (key ?? "s").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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

        guard let (code, keyDisplay) = keyMap[normalizedKey] else {
            return .defaultHotkey
        }

        let rawMods = (modifiers ?? "control+option")
            .lowercased()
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
            return .defaultHotkey
        }

        return HotkeySpec(
            keyCode: code,
            modifiers: modMask,
            displayLabel: modSymbols.joined() + keyDisplay
        )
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
          AntigravityAppshot                        Launch the menu-bar helper (global hotkey: ⌃⌥S)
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
          --output-dir <dir>           Write captures to private (0700) <dir> instead of ~/.gemini/appshots
          --max-history <n>            Keep newest <n> managed capture folders (default: MaxHistory setting or 30)
          --json                       Print captured metadata JSON to stdout
        """
    }
}
