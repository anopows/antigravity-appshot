import AppKit
import Foundation

private func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

private struct BundleCheckResult: Codable {
    let ok: Bool
    let version: String
    let bundle_id: String
    let bundle_path: String
    let executable_path: String
}

private func runDoctorCLI(json: Bool) -> Int32 {
    let report = WindowCapture.buildDoctorReport()
    if json {
        printJSON(report)
        return report.ready ? 0 : 1
    }

    func mark(_ ok: Bool) -> String { ok ? "[OK]" : "[MISSING]" }
    print("Antigravity Appshot v\(report.version) — Self-Check")
    print("  macOS:             \(report.macos_version)")
    print("  Bundle ID:         \(report.bundle_id)")
    print("  Hotkey:            \(report.hotkey)")
    print("  Screen Recording:  \(mark(report.screen_recording_granted))")
    print("  Accessibility:     \(mark(report.accessibility_granted))")
    print("  Antigravity.app:   \(mark(report.antigravity_installed)) \(report.antigravity_path)")
    print("  AGY Plugin:        \(mark(report.plugin_installed)) \(report.plugin_dir)")
    print("  LaunchAgent:       \(mark(report.launch_agent_installed))")
    print("  Storage Folder:    \(mark(report.storage_dir_writable)) \(report.storage_dir)")

    if !report.ready {
        print("")
        print("Next steps:")
        if !report.screen_recording_granted {
            print("  • Grant Screen Recording to 'Antigravity Appshot' in System Settings → Privacy & Security → Screen Recording")
        }
        if !report.accessibility_granted {
            print("  • Grant Accessibility to 'Antigravity Appshot' in System Settings → Privacy & Security → Accessibility")
        }
        if !report.antigravity_installed {
            print("  • Install Google Antigravity in /Applications/Antigravity.app")
        }
        if !report.plugin_installed {
            print("  • Run ./install.sh to install the Antigravity plugin into ~/.gemini/config/plugins/antigravity-appshot")
        }
        return 1
    }

    print("")
    print("All checks passed. Press \(report.hotkey) from any window to capture and beam it into Antigravity.")
    return 0
}

private func runCheckBundle() -> Int32 {
    let bundleID = Bundle.main.bundleIdentifier ?? ""
    let bundlePath = Bundle.main.bundlePath
    let execPath = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ""
    let ok = bundleID == AppshotConstants.bundleIdentifier && bundlePath.hasSuffix(".app")
    printJSON(
        BundleCheckResult(
            ok: ok,
            version: AppshotConstants.appVersion,
            bundle_id: bundleID,
            bundle_path: bundlePath,
            executable_path: execPath
        )
    )
    return ok ? 0 : 1
}

let command = AppshotCore.parseCLIArguments(Array(CommandLine.arguments.dropFirst()))

switch command {
case .help:
    print(AppshotCore.usageText)
    exit(0)

case .version:
    print("antigravity-appshot \(AppshotConstants.appVersion)")
    exit(0)

case .checkBundle:
    exit(runCheckBundle())

case .doctor(let json):
    exit(runDoctorCLI(json: json))

case .capture(let options):
    let snapshot = WindowCapture.snapshotFrontmostApp()
    let outcome: CaptureOutcome?
    if options.showShutterFlash {
        // Service the AppKit main run loop briefly so the borderless shutter overlay actually renders and fades out
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
        }
        var captured: CaptureOutcome?
        var finished = false
        DispatchQueue.global(qos: .userInitiated).async {
            captured = WindowCapture.performCapture(snapshot: snapshot, options: options)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                finished = true
            }
        }
        while !finished {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        outcome = captured
    } else {
        outcome = WindowCapture.performCapture(snapshot: snapshot, options: options)
    }
    guard let outcome else {
        fputs("antigravity-appshot: capture failed\n", stderr)
        exit(1)
    }
    if options.jsonOutput {
        printJSON(outcome.meta)
    } else {
        print(outcome.metaPath)
    }
    exit(0)

case .error(let msg):
    fputs("antigravity-appshot: \(msg)\n\n\(AppshotCore.usageText)\n", stderr)
    exit(2)

case .runApp:
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
