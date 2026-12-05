import Carbon
import Darwin
import Foundation

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: \(message)\n", stderr)
    }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    if actual == expected {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: \(message) — expected \(expected), got \(actual)\n", stderr)
    }
}

// 1. URL heuristic and AX role tests
expect(AppshotCore.looksLikeBrowserURL("https://github.com/anopows/antigravity-appshot"), "https URL")
expect(AppshotCore.looksLikeBrowserURL("http://localhost:3000/dashboard"), "http localhost URL")
expect(AppshotCore.looksLikeBrowserURL("localhost:8080/api"), "bare localhost URL")
expect(AppshotCore.looksLikeBrowserURL("docs.example.org/guide"), "domain with .org/")
expect(!AppshotCore.looksLikeBrowserURL(""), "empty string is not URL")
expect(!AppshotCore.looksLikeBrowserURL("hello world https://example.com"), "string with spaces is not URL")
expect(!AppshotCore.looksLikeBrowserURL("https://"), "bare scheme is not URL")

expect(AppshotCore.isPageURLAXRole("AXWebArea"), "AXWebArea allowed for page URL")
expect(AppshotCore.isPageURLAXRole("AXWindow"), "AXWindow allowed for page URL")
expect(AppshotCore.isPageURLAXRole("AXTextField"), "AXTextField allowed for page URL")
expect(!AppshotCore.isPageURLAXRole("AXLink"), "AXLink rejected as page URL")
expect(!AppshotCore.isPageURLAXRole("AXStaticText"), "AXStaticText rejected as page URL")

// 2. Browser AppleScript map
expect(AppshotCore.appleScriptForBrowserURL(bundleID: "com.google.Chrome")?.contains("Google Chrome") == true, "Chrome script")
expect(AppshotCore.appleScriptForBrowserURL(bundleID: "com.apple.Safari")?.contains("Safari") == true, "Safari script")
expect(AppshotCore.appleScriptForBrowserURL(bundleID: "company.thebrowser.Browser")?.contains("Arc") == true, "Arc script")
expect(AppshotCore.appleScriptForBrowserURL(bundleID: "com.brave.Browser")?.contains("Brave Browser") == true, "Brave script")
expect(AppshotCore.appleScriptForBrowserURL(bundleID: "com.microsoft.edgemac")?.contains("Microsoft Edge") == true, "Edge script")
expect(AppshotCore.appleScriptForBrowserURL(bundleID: "com.unknown.App") == nil, "unknown app returns nil")

// 3. Deduplication & clipping
let deduped = AppshotCore.deduplicateAndClipLines(
    ["A", "  Hello  ", "Hello", "World", String(repeating: "x", count: 30)],
    maxLineChars: 10,
    maxTotalChars: 100
)
expectEqual(deduped, "Hello\nWorld\nxxxxxxxxxx...", "dedup and clip lines")

let capped = AppshotCore.deduplicateAndClipLines(
    ["Line One", "Line Two", "Line Three"],
    maxLineChars: 100,
    maxTotalChars: 15
)
expectEqual(capped, "Line One\nLine Two", "cap total chars")

// 4. Hotkey parsing (Double Shift default + Ctrl+Option+A fallback + custom)
expectEqual(HotkeySpec.parse(preset: nil, key: nil, modifiers: nil), HotkeySpec.defaultHotkey, "default hotkey is Double Shift")
expectEqual(HotkeySpec.defaultHotkey.displayLabel, "⇧+⇧", "default hotkey label")
expectEqual(HotkeySpec.parse(preset: "ctrl+opt+a", key: nil, modifiers: nil), HotkeySpec.fallbackKeyCombo, "ctrl+opt+a preset")
expectEqual(HotkeySpec.fallbackKeyCombo.displayLabel, "⌃⌥A", "fallback combo label")
expectEqual(HotkeySpec.parse(preset: "double-command", key: nil, modifiers: nil).displayLabel, "⌘+⌘", "double command preset")
expectEqual(HotkeySpec.parse(preset: "double-option", key: nil, modifiers: nil).displayLabel, "⌥+⌥", "double option preset")
let customHK = HotkeySpec.parse(preset: "double-shift", key: "A", modifiers: "command+shift")
expectEqual(customHK.keyCode, UInt32(kVK_ANSI_A), "custom hotkey keycode overrides preset")
expectEqual(customHK.modifiers, UInt32(cmdKey | shiftKey), "custom hotkey modifiers")
expectEqual(customHK.displayLabel, "⇧⌘A", "custom hotkey label")
expectEqual(HotkeySpec.parse(key: "invalid", modifiers: "control"), HotkeySpec.fallbackKeyCombo, "invalid key falls back to ⌃⌥A")
expectEqual(HotkeySpec.parse(key: "a", modifiers: "none"), HotkeySpec.fallbackKeyCombo, "empty modifiers falls back to ⌃⌥A")

// 4b. DoubleModifierChordTracker state machine (simultaneous Left+Right Shift + fast-typing guard)
do {
    var tracker = DoubleModifierChordTracker(kind: .shift)
    let leftOnly = DoubleModifierKind.shift.leftDeviceMask | (1 << 17)
    let bothShift = DoubleModifierKind.shift.leftDeviceMask | DoubleModifierKind.shift.rightDeviceMask | (1 << 17)
    let withCmd = bothShift | (1 << 20)

    // Clean chord: Left Shift -> Right Shift with no intervening key -> fires once
    expect(!tracker.handleFlagsChanged(rawModifierFlags: leftOnly, timestamp: 1.0) { _, _ in false }, "first shift down does not fire")
    expect(tracker.handleFlagsChanged(rawModifierFlags: bothShift, timestamp: 1.08) { _, _ in false }, "both shifts down fires")
    expect(!tracker.handleFlagsChanged(rawModifierFlags: bothShift, timestamp: 1.12) { _, _ in false }, "held shifts do not double-fire")
    expect(!tracker.handleFlagsChanged(rawModifierFlags: 0, timestamp: 1.25) { _, _ in false }, "release resets")
    expectEqual(tracker.state, .idle, "state returns to idle after release")

    // Fast-typing guard: Left Shift -> letter key pressed -> Right Shift -> MUST NOT fire
    expect(!tracker.handleFlagsChanged(rawModifierFlags: leftOnly, timestamp: 2.0) { _, _ in false }, "typing shift down")
    expect(!tracker.handleFlagsChanged(rawModifierFlags: bothShift, timestamp: 2.09) { _, _ in true }, "intervening key cancels chord")
    expectEqual(tracker.state, .cancelled, "state marked cancelled after intervening key")
    expect(!tracker.handleFlagsChanged(rawModifierFlags: 0, timestamp: 2.2) { _, _ in false }, "release after cancel resets")

    // Other modifier held (Cmd + Both Shift) -> MUST NOT fire
    expect(!tracker.handleFlagsChanged(rawModifierFlags: withCmd, timestamp: 3.0) { _, _ in false }, "other modifier cancels chord")
    expectEqual(tracker.state, .cancelled, "state marked cancelled when Cmd is held")
}

// 4c. Electron AX enablement, private browsing detection, URL shortening, and AX tree rendering
expect(AppshotCore.shouldEnableManualAccessibility(bundleID: "com.google.Chrome"), "Chrome enables manual AX")
expect(AppshotCore.shouldEnableManualAccessibility(bundleID: "com.microsoft.VSCode"), "VS Code enables manual AX")
expect(!AppshotCore.shouldEnableManualAccessibility(bundleID: "com.apple.TextEdit"), "TextEdit does not force manual AX")

expect(AppshotCore.isPrivateBrowserWindow(bundleID: "com.google.Chrome", windowTitle: "GitHub - Google Chrome (Incognito)"), "Chrome Incognito detected")
expect(AppshotCore.isPrivateBrowserWindow(bundleID: "com.apple.Safari", windowTitle: "Example — Private Browsing"), "Safari Private detected")
expect(AppshotCore.isPrivateBrowserWindow(bundleID: "com.apple.Safari", windowTitle: "Beispiel — Privates Surfen"), "German Safari Private detected")
expect(!AppshotCore.isPrivateBrowserWindow(bundleID: "com.google.Chrome", windowTitle: "Antigravity Docs"), "Normal Chrome window not private")
expect(!AppshotCore.isPrivateBrowserWindow(bundleID: "com.google.Chrome", windowTitle: "How to use Incognito mode - Google Chrome"), "Page mentioning Incognito in title not falsely flagged private")

let longTrackingURL = "https://example.com/docs/api/reference?utm_source=newsletter&utm_medium=email&utm_campaign=launch_2026_very_long_tracking_token_xyz"
let shortenedURL = AppshotCore.shortenInlineURL(longTrackingURL, maxLength: 60)
expectEqual(shortenedURL, "https://example.com/docs/api/reference?…", "inline URL strips noisy query")

let sampleTree = AXTreeNode(
    role: "AXWindow",
    title: "Dashboard",
    children: [
        AXTreeNode(role: "AXGroup", children: [
            AXTreeNode(role: "AXGenericElement", children: [
                AXTreeNode(role: "AXHeading", children: [
                    AXTreeNode(role: "AXStaticText", value: "System Status"),
                ]),
                AXTreeNode(role: "AXButton", children: [
                    AXTreeNode(role: "AXStaticText", value: "Deploy"),
                    AXTreeNode(role: "AXStaticText", value: "Now"),
                ]),
                AXTreeNode(role: "AXTextField", title: "Filter", value: "errors", isFocused: true),
                AXTreeNode(role: "AXStaticText", value: "All green"),
                AXTreeNode(role: "AXStaticText", value: "All green"),
                AXTreeNode(role: "AXStaticText", description: "Badge A"),
                AXTreeNode(role: "AXStaticText", description: "Badge B"),
            ]),
        ]),
    ]
)
let renderedTree = AppshotCore.renderAXTree(sampleTree)
expect(renderedTree.contains("[Window] Dashboard"), "tree renders window")
expect(renderedTree.contains("[Heading] System Status"), "heading flattens static text")
expect(renderedTree.contains("[Button] Deploy Now"), "button flattens child text")
expect(renderedTree.contains("[TextField] Filter = errors [focused]"), "focused text field renders value and focused marker")
expect(!renderedTree.contains("[Group]") && !renderedTree.contains("[GenericElement]"), "div-soup wrappers pruned")
expectEqual(renderedTree.components(separatedBy: "All green").count - 1, 1, "adjacent duplicate static text deduped")
expect(renderedTree.contains("Badge A") && renderedTree.contains("Badge B"), "adjacent description-only static text preserved")

// 5. CLI argument parsing (order-independent --no-clipboard + --beam, nil maxHistory default)
expectEqual(AppshotCore.parseCLIArguments([]), .runApp, "empty args -> runApp")
expectEqual(AppshotCore.parseCLIArguments(["-psn_0_12345"]), .runApp, "LaunchServices psn ignored")
expectEqual(AppshotCore.parseCLIArguments(["--help"]), .help, "--help")
expectEqual(AppshotCore.parseCLIArguments(["--version"]), .version, "--version")
expectEqual(AppshotCore.parseCLIArguments(["--check-bundle"]), .checkBundle, "--check-bundle")
expectEqual(AppshotCore.parseCLIArguments(["--doctor", "--json"]), .doctor(json: true), "--doctor --json")
expectEqual(
    AppshotCore.parseCLIArguments(["--capture", "--beam", "--no-clipboard", "--json"]),
    .capture(CaptureOptions(beam: true, openAntigravity: true, copyToClipboard: false, jsonOutput: true)),
    "capture flags (--beam --no-clipboard)"
)
expectEqual(
    AppshotCore.parseCLIArguments(["--no-clipboard", "--beam", "--allow-fullscreen-fallback", "--include-shadow", "--max-dimension", "1920", "--flash"]),
    .capture(CaptureOptions(beam: true, openAntigravity: true, copyToClipboard: false, allowFullscreenFallback: true, includeShadow: true, showShutterFlash: true, maxImageDimension: 1920)),
    "order-independent (--no-clipboard --beam --include-shadow --max-dimension --flash)"
)
if case .error = AppshotCore.parseCLIArguments(["--unknown-flag"]) {
    passed += 1
} else {
    failed += 1
    fputs("FAIL: unknown flag should return .error\n", stderr)
}

// 6. Timestamp folder validation
expect(AppshotCore.isTimestampCaptureFolder("20261204T180500Z"), "valid timestamp folder")
expect(AppshotCore.isTimestampCaptureFolder("20261204T180500Z-2"), "valid collision timestamp folder")
expect(!AppshotCore.isTimestampCaptureFolder("2026-notes"), "unrelated folder rejected")
expect(!AppshotCore.isTimestampCaptureFolder("latest.json"), "file name rejected")

// 7. Private storage checks, atomic allocation, metadata write, managed-only pruning
let fm = FileManager.default
let tmpRoot = fm.temporaryDirectory.appendingPathComponent("appshot-swift-tests-\(UUID().uuidString)")
defer { try? fm.removeItem(at: tmpRoot) }

let storageDir = tmpRoot.appendingPathComponent("private-appshots", isDirectory: true)
let envDir = AppshotCore.defaultStorageDir(env: ["ANTIGRAVITY_APPSHOT_DIR": storageDir.path])
expectEqual(envDir.path, storageDir.path, "env override storage dir")
let homeOverrideDir = AppshotCore.defaultStorageDir(env: ["HOME": tmpRoot.path])
expectEqual(homeOverrideDir.path, tmpRoot.appendingPathComponent(".gemini/appshots").path, "HOME env override storage dir")

do {
    try fm.createDirectory(at: tmpRoot, withIntermediateDirectories: true)

    // Insecure (0755) existing custom directory must be rejected when tightenExistingPermissions is false
    let sharedDir = tmpRoot.appendingPathComponent("shared-dir", isDirectory: true)
    try fm.createDirectory(at: sharedDir, withIntermediateDirectories: true)
    _ = chmod(sharedDir.path, 0o755)
    var rejectedInsecure = false
    do {
        try AppshotCore.ensurePrivateDirectory(sharedDir, tightenExistingPermissions: false, fm: fm)
    } catch {
        rejectedInsecure = true
    }
    expect(rejectedInsecure, "rejects 0755 custom output dir without mutating")

    // Symlinked storage directory must be rejected
    let linkDir = tmpRoot.appendingPathComponent("link-dir")
    try fm.createSymbolicLink(at: linkDir, withDestinationURL: sharedDir)
    var rejectedSymlink = false
    do {
        try AppshotCore.ensurePrivateDirectory(linkDir, tightenExistingPermissions: true, fm: fm)
    } catch {
        rejectedSymlink = true
    }
    expect(rejectedSymlink, "rejects symlink storage dir")

    // Allocate capture dirs atomically (creating private storageDir with 0700)
    let d1 = try AppshotCore.allocateCaptureDirectory(baseDir: storageDir, timestamp: "20261204T100001Z", fm: fm)
    let d1Dup = try AppshotCore.allocateCaptureDirectory(baseDir: storageDir, timestamp: "20261204T100001Z", fm: fm)
    expectEqual(d1.lastPathComponent, "20261204T100001Z", "first capture dir name")
    expectEqual(d1Dup.lastPathComponent, "20261204T100001Z-1", "collision capture dir suffix")

    let d2 = try AppshotCore.allocateCaptureDirectory(baseDir: storageDir, timestamp: "20261204T100002Z", fm: fm)
    let d3 = try AppshotCore.allocateCaptureDirectory(baseDir: storageDir, timestamp: "20261204T100003Z", fm: fm)

    // Create an UNMANAGED folder that even matches the timestamp naming pattern — must NEVER be pruned!
    let unmanagedTsDir = storageDir.appendingPathComponent("20261204T090000Z", isDirectory: true)
    try fm.createDirectory(at: unmanagedTsDir, withIntermediateDirectories: true)

    // Write valid metadata into managed capture directories
    for (dir, ts, epoch) in [
        (d1, "20261204T100001Z", 1796400001),
        (d1Dup, "20261204T100001Z", 1796400001),
        (d2, "20261204T100002Z", 1796400002),
        (d3, "20261204T100003Z", 1796400003),
    ] {
        let m = AppshotMeta(
            app_name: "Safari",
            bundle_id: "com.apple.Safari",
            pid: 42,
            window_id: 99,
            window_title: "GitHub",
            url: "https://github.com",
            ax_trusted: true,
            ax_text: "Sample text",
            timestamp: ts,
            captured_epoch: epoch,
            image_path: dir.appendingPathComponent("window.png").path,
            captured_window_only: true
        )
        let written = try AppshotCore.writeMetadata(m, captureDir: dir, baseDir: storageDir)
        expect(fm.fileExists(atPath: written.path), "meta.json exists for \(dir.lastPathComponent)")
    }

    let latestData = try Data(contentsOf: storageDir.appendingPathComponent("latest.json"))
    let decoded = try JSONDecoder().decode(AppshotMeta.self, from: latestData)
    expectEqual(decoded.timestamp, "20261204T100003Z", "latest.json matches newest capture")

    let removed = AppshotCore.pruneOldCaptures(in: storageDir, keepNewest: 2, fm: fm)
    expectEqual(removed, 2, "pruned 2 oldest managed timestamp folders")
    expect(fm.fileExists(atPath: d3.path), "newest kept")
    expect(fm.fileExists(atPath: d2.path), "second newest kept")
    expect(!fm.fileExists(atPath: d1.path), "oldest managed pruned")
    expect(fm.fileExists(atPath: unmanagedTsDir.path), "unmanaged timestamp-named folder preserved")
} catch {
    failed += 1
    fputs("FAIL: storage test threw error: \(error)\n", stderr)
}

print("Swift unit tests: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
